#import "Audio.h"
#import "Gain.h"
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <AppKit/AppKit.h>
#import <libproc.h>
#import <unistd.h>

static const AudioObjectPropertyScope global = kAudioObjectPropertyScopeGlobal;
static const AudioObjectPropertyScope outScope = kAudioObjectPropertyScopeOutput;
static const AudioObjectPropertyScope inScope = kAudioObjectPropertyScopeInput;

static BOOL readValue(AudioObjectID obj, UInt32 selector, void *value, UInt32 size) {
    AudioObjectPropertyAddress a = {selector, global, kAudioObjectPropertyElementMain};
    UInt32 bytes = size;
    return obj && !AudioObjectGetPropertyData(obj, &a, 0, NULL, &bytes, value) && size == bytes;
}

static UInt32 number(AudioObjectID obj, UInt32 selector) {
    UInt32 value = 0;
    return readValue(obj, selector, &value, sizeof value) ? value : 0;
}

static NSString *stringValue(AudioObjectID obj, UInt32 selector) {
    CFStringRef value = NULL;
    if (!readValue(obj, selector, &value, sizeof value)) return nil;
    return CFBridgingRelease(value);
}

static NSArray<NSNumber *> *objects(AudioObjectID obj, UInt32 selector, UInt32 scope) {
    AudioObjectPropertyAddress a = {selector, scope, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (!obj || AudioObjectGetPropertyDataSize(obj, &a, 0, NULL, &size)) return nil;
    if (!size) return @[];
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(obj, &a, 0, NULL, &size, data.mutableBytes)) return nil;
    const AudioObjectID *ids = data.bytes;
    NSMutableArray *result = [NSMutableArray array];
    for (size_t i = 0; i < size / sizeof(*ids); ++i) [result addObject:@(ids[i])];
    return result;
}

static BOOL streamFormat(AudioObjectID stream, AudioStreamBasicDescription *fmt) {
    return readValue(stream, kAudioStreamPropertyVirtualFormat, fmt, sizeof *fmt)
        && fmt->mFormatID == kAudioFormatLinearPCM && (fmt->mFormatFlags & kAudioFormatFlagIsFloat)
        && fmt->mBitsPerChannel == 32 && fmt->mChannelsPerFrame >= 1 && fmt->mChannelsPerFrame <= 2
        && fmt->mBytesPerFrame == fmt->mChannelsPerFrame * sizeof(float);
}

static OSStatus render(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *in,
                       const AudioTimeStamp *inTime, AudioBufferList *out,
                       const AudioTimeStamp *outTime, void *context) {
    FYGain *g = context;
    if (!out || !in || in->mNumberBuffers != 1 || out->mNumberBuffers != 1) {
        atomic_store(&g->invalid, 1);
        return noErr;
    }
    const AudioBuffer *src = &in->mBuffers[0];
    AudioBuffer *dst = &out->mBuffers[0];
    if (!src->mData || !dst->mData || !src->mDataByteSize) return noErr;
    if (!src->mNumberChannels || src->mNumberChannels != dst->mNumberChannels
        || src->mDataByteSize != dst->mDataByteSize) {
        atomic_store(&g->invalid, 1);
        return noErr;
    }
    FYProcess(g, src->mData, dst->mData, src->mDataByteSize / sizeof(float) / src->mNumberChannels,
              src->mNumberChannels);
    atomic_fetch_add_explicit(&g->callbacks, 1, memory_order_relaxed);
    return noErr;
}

@interface FYRoute : NSObject {
    AudioObjectID _tap, _aggregate;
    AudioDeviceIOProcID _proc;
    FYGain _gain;
    BOOL _started;
    unsigned _lastCallbacks;
    NSTimeInterval _lastSeen;
}
@property(copy) NSArray<NSNumber *> *ids;
- (NSString *)start:(NSString *)deviceUID level:(unsigned)level;
- (void)setLevel:(unsigned)level;
- (NSString *)check;
- (void)stop;
@end

@implementation FYRoute
- (NSString *)start:(NSString *)deviceUID level:(unsigned)level {
    CATapDescription *tap = [[CATapDescription alloc] initWithProcesses:_ids
                                                          andDeviceUID:deviceUID withStream:0];
    if (!tap) return @"无法连接输出设备";
    tap.UUID = NSUUID.UUID;
    tap.name = @"分音 · 应用音量";
    tap.privateTap = YES;
    tap.muteBehavior = CATapMutedWhenTapped;
    OSStatus err = AudioHardwareCreateProcessTap(tap, &_tap);
    if (err) return [NSString stringWithFormat:@"无法接入音频 (%d)，请检查权限", (int)err];

    NSString *uid = stringValue(_tap, kAudioTapPropertyUID) ?: tap.UUID.UUIDString;
    if (!uid) return @"无法读取音频通道";
    NSDictionary *config = @{
        @kAudioAggregateDeviceNameKey: @"分音 · 本地混音",
        @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceIsStackedKey: @NO,
        @kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
        @kAudioAggregateDeviceSubDeviceListKey: @[@{
            @kAudioSubDeviceUIDKey: deviceUID, @kAudioSubDeviceInputChannelsKey: @0
        }],
        @kAudioAggregateDeviceTapListKey: @[@{
            @kAudioSubTapUIDKey: uid, @kAudioSubTapDriftCompensationKey: @YES
        }],
        @kAudioAggregateDeviceTapAutoStartKey: @NO
    };
    err = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config, &_aggregate);
    if (err) return [NSString stringWithFormat:@"无法建立混音设备 (%d)", (int)err];

    // Never copy an additional input (e.g. a duplex interface's microphone) to the output.
    NSArray *inputs = objects(_aggregate, kAudioDevicePropertyStreams, inScope);
    NSArray *outputs = objects(_aggregate, kAudioDevicePropertyStreams, outScope);
    AudioStreamBasicDescription input = {0}, output = {0};
    if (inputs.count != 1 || outputs.count != 1
        || !streamFormat([inputs.firstObject unsignedIntValue], &input)
        || !streamFormat([outputs.firstObject unsignedIntValue], &output)
        || input.mChannelsPerFrame != output.mChannelsPerFrame
        || input.mSampleRate != output.mSampleRate) return @"请使用单声道或立体声输出设备";

    FYInit(&_gain, level, (unsigned)output.mSampleRate);
    err = AudioDeviceCreateIOProcID(_aggregate, render, &_gain, &_proc);
    if (!err) err = AudioDeviceStart(_aggregate, _proc);
    if (err) return [NSString stringWithFormat:@"启动失败 (%d)，请检查权限", (int)err];
    _started = YES;
    _lastSeen = NSProcessInfo.processInfo.systemUptime;
    return nil;
}

- (NSString *)check {
    if (atomic_load(&_gain.invalid)) return @"输出格式已改变，请重试";
    unsigned ticks = atomic_load(&_gain.callbacks);
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (ticks != _lastCallbacks) _lastSeen = now;
    _lastCallbacks = ticks;
    return now - _lastSeen > 3 ? @"音频无响应，请检查权限后重试" : nil;
}

- (void)setLevel:(unsigned)level {
    atomic_store_explicit(&_gain.percent, level, memory_order_relaxed);
}

- (void)stop {
    if (_started) AudioDeviceStop(_aggregate, _proc);
    if (_proc) AudioDeviceDestroyIOProcID(_aggregate, _proc);
    if (_aggregate) AudioHardwareDestroyAggregateDevice(_aggregate);
    if (_tap) AudioHardwareDestroyProcessTap(_tap);
    _started = NO;
    _proc = NULL;
    _aggregate = _tap = 0;
}

- (void)dealloc { [self stop]; }
@end

@interface FYSource ()
@property(copy) NSArray<NSNumber *> *ids;
@end
@implementation FYSource
@end
@implementation FYScan
@end

// Find the outer app for audio services bundled inside Chrome, Electron and other apps.
static FYSource *identify(pid_t pid, AudioObjectID process) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    NSString *executable = proc_pidpath(pid, path, sizeof path) > 0 ? @(path) : nil;
    NSRange end = executable ? [executable rangeOfString:@".app/"] : NSMakeRange(NSNotFound, 0);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSURL *url = end.location == NSNotFound ? app.bundleURL :
        [NSURL fileURLWithPath:[executable substringToIndex:NSMaxRange(end)-1]];
    NSString *identifier = url ? [NSBundle bundleWithURL:url].bundleIdentifier : nil;
    identifier = identifier ?: app.bundleIdentifier ?: stringValue(process, kAudioProcessPropertyBundleID);
    FYSource *source = [FYSource new];
    source.url = url;
    source.key = identifier.length ? identifier : (executable ?: [NSString stringWithFormat:@"pid:%d", pid]);
    if (url) {
        source.name = [NSFileManager.defaultManager displayNameAtPath:url.path];
        if ([source.name hasSuffix:@".app"]) source.name = source.name.stringByDeletingPathExtension;
    }
    if (!source.name.length) source.name = app.localizedName ?: executable.lastPathComponent ?: source.key;
    return source;
}

@implementation FYMixer {
    NSMutableDictionary<NSString *, FYRoute *> *_routes;
    NSMutableDictionary<NSString *, NSString *> *_errors;
    NSMutableDictionary<NSString *, FYSource *> *_recent;
    NSMutableDictionary<NSString *, NSNumber *> *_lastActive;
    NSString *_device;
    AudioObjectID _deviceID;
    double _rate;
    AudioObjectPropertyListenerBlock _listener;
    NSMutableSet<NSNumber *> *_observed;
}

- (instancetype)init {
    if ((self = [super init])) {
        _routes = [NSMutableDictionary dictionary];
        _errors = [NSMutableDictionary dictionary];
        _recent = [NSMutableDictionary dictionary];
        _lastActive = [NSMutableDictionary dictionary];
    }
    return self;
}

// React to route changes and playback starts immediately. The timer also catches
// notifications missed while the audio server is restarting or the Mac is asleep.
- (void)listen:(BOOL)add object:(AudioObjectID)obj selector:(UInt32)selector {
    AudioObjectPropertyAddress a = {selector, global, kAudioObjectPropertyElementMain};
    if (add) AudioObjectAddPropertyListenerBlock(obj, &a, dispatch_get_main_queue(), _listener);
    else AudioObjectRemovePropertyListenerBlock(obj, &a, dispatch_get_main_queue(), _listener);
}

- (void)observeChanges:(dispatch_block_t)changed {
    _observed = [NSMutableSet set];
    _listener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) { changed(); };
    [self listen:YES object:kAudioObjectSystemObject selector:kAudioHardwarePropertyDefaultOutputDevice];
    [self listen:YES object:kAudioObjectSystemObject selector:kAudioHardwarePropertyProcessObjectList];
}

- (void)observeProcesses:(NSArray<NSNumber *> *)processes {
    NSSet *live = [NSSet setWithArray:processes];
    for (NSNumber *p in _observed.allObjects) {
        if (![live containsObject:p]) {
            [self listen:NO object:p.unsignedIntValue selector:kAudioProcessPropertyIsRunningOutput];
            [_observed removeObject:p];
        }
    }
    for (NSNumber *p in live) {
        if (![_observed containsObject:p]) {
            [self listen:YES object:p.unsignedIntValue selector:kAudioProcessPropertyIsRunningOutput];
            [_observed addObject:p];
        }
    }
}

- (void)shutdown {
    [self observeProcesses:@[]];
    [self listen:NO object:kAudioObjectSystemObject selector:kAudioHardwarePropertyDefaultOutputDevice];
    [self listen:NO object:kAudioObjectSystemObject selector:kAudioHardwarePropertyProcessObjectList];
    _listener = nil;
    [self reset];
}

- (void)reset {
    for (FYRoute *route in _routes.allValues) [route stop];
    [_routes removeAllObjects];
    [_errors removeAllObjects];
}

- (void)adjust:(NSString *)key level:(unsigned)level {
    [_errors removeObjectForKey:key];
    if (level >= 100) {
        [_routes[key] stop];
        [_routes removeObjectForKey:key];
    } else {
        [_routes[key] setLevel:level];
    }
}

- (FYScan *)scan:(NSDictionary<NSString *, NSNumber *> *)levels {
    FYScan *scan = [FYScan new];
    AudioObjectID device = number(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice);
    NSString *uid = stringValue(device, kAudioDevicePropertyDeviceUID);
    scan.output = stringValue(device, kAudioObjectPropertyName) ?: @"未连接输出设备";
    double rate = 0;
    readValue(device, kAudioDevicePropertyNominalSampleRate, &rate, sizeof rate);
    if (device != _deviceID || ![uid isEqual:_device] || _rate != rate) {
        [self reset];
        _device = uid;
        _deviceID = device;
        _rate = rate;
    }
    NSArray *processes = objects(kAudioObjectSystemObject, kAudioHardwarePropertyProcessObjectList, global);
    if (!uid || !processes) {
        [self reset];
        scan.problem = !uid ? @"请连接扬声器或耳机" : @"暂时无法获取应用列表";
        return scan;
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    [self observeProcesses:levels.count ? processes : @[]];
    NSMutableDictionary<NSString *, FYSource *> *playing = [NSMutableDictionary dictionary];
    for (NSNumber *obj in [processes sortedArrayUsingSelector:@selector(compare:)]) {
        AudioObjectID p = obj.unsignedIntValue;
        pid_t pid = (pid_t)number(p, kAudioProcessPropertyPID);
        if (pid <= 0 || pid == getpid() || !number(p, kAudioProcessPropertyIsRunningOutput)) continue;
        NSArray *devices = objects(p, kAudioProcessPropertyDevices, outScope);
        if (devices.count && ![devices containsObject:@(device)]) continue;
        FYSource *s = identify(pid, p);
        if ([s.key isEqual:NSBundle.mainBundle.bundleIdentifier]) continue;
        s.active = YES;
        s.ids = [(playing[s.key].ids ?: @[]) arrayByAddingObject:obj];
        playing[s.key] = s;
        _recent[s.key] = s;
        _lastActive[s.key] = @(now);
    }

    // Keep paused rows briefly so users can finish dragging after playback stops.
    NSMutableArray<FYSource *> *visible = [NSMutableArray array];
    for (NSString *key in _recent.allKeys) {
        FYSource *s = playing[key];
        unsigned level = levels[key] ? levels[key].unsignedIntValue : 100;
        FYRoute *route = _routes[key];
        if (!s || level == 100 || (route && ![route.ids isEqual:s.ids])) {
            [self adjust:key level:100];
            route = nil;
        }
        if (!s) {
            if (now - _lastActive[key].doubleValue > 15) {
                [_recent removeObjectForKey:key];
                [_lastActive removeObjectForKey:key];
                continue;
            }
            FYSource *old = _recent[key];
            s = [FYSource new];
            s.name = old.name;
            s.url = old.url;
            s.key = key;
        } else if (level < 100 && !_errors[key]) {
            NSString *error;
            if (!route) {
                route = [FYRoute new];
                route.ids = s.ids;
                error = [route start:uid level:level];
            } else {
                [route setLevel:level];
                error = [route check];
            }
            if (error) {
                [route stop];
                [_routes removeObjectForKey:key];
                _errors[key] = error;
            } else {
                _routes[key] = route;
            }
        }
        s.problem = _errors[key];
        [visible addObject:s];
    }
    scan.sources = [visible sortedArrayUsingComparator:^NSComparisonResult(FYSource *a, FYSource *b) {
        NSComparisonResult r = [a.name localizedStandardCompare:b.name];
        return r == NSOrderedSame ? [a.key compare:b.key] : r;
    }];
    return scan;
}
@end
