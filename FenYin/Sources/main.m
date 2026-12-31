#import <Cocoa/Cocoa.h>
#import "Audio.h"
#import "Gain.h"

static const CGFloat width = 372, rowHeight = 70;
static NSString *const settingsKey = @"appLevels.v1";

static NSImage *symbol(NSString *name) {
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
}

static NSTextField *label(NSView *in, NSRect frame, NSString *text, CGFloat size, NSFontWeight weight) {
    NSTextField *v = [NSTextField labelWithString:text];
    v.font = [NSFont systemFontOfSize:size weight:weight];
    v.frame = frame;
    v.lineBreakMode = NSLineBreakByTruncatingTail;
    v.maximumNumberOfLines = 1;
    [in addSubview:v];
    return v;
}

static NSButton *button(NSView *in, NSRect frame, NSString *title, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.bordered = NO;
    b.bezelStyle = NSBezelStyleRegularSquare;
    b.frame = frame;
    b.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    b.contentTintColor = NSColor.secondaryLabelColor;
    [in addSubview:b];
    return b;
}

static NSImageView *icon(NSView *in, NSRect frame, NSImage *image) {
    NSImageView *view = [[NSImageView alloc] initWithFrame:frame];
    view.image = image;
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    [in addSubview:view];
    return view;
}

@interface FYView : NSView
@end
@implementation FYView
- (BOOL)isFlipped { return YES; }
@end

@interface FYRow : FYView
@property(copy) NSString *key;
@property(copy) void (^changed)(NSString *, unsigned, BOOL);
@property BOOL muted, failed;
@property(strong) NSButton *speaker, *percent;
@property(strong) NSSlider *slider;
@property(strong) NSTextField *title;
@property(strong) NSImageView *logo;
- (instancetype)initWithSource:(FYSource *)source;
- (void)update:(FYSource *)source settings:(NSDictionary *)settings paused:(BOOL)paused;
@end

@implementation FYRow
- (instancetype)initWithSource:(FYSource *)source {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, width - 28, rowHeight)])) {
        _key = source.key;
        NSImage *image = source.url ? [NSWorkspace.sharedWorkspace iconForFile:source.url.path] : symbol(@"app.fill");
        _logo = icon(self, NSMakeRect(10, 12, 40, 40), image);
        _title = label(self, NSMakeRect(60, 11, 186, 20), source.name, 13, NSFontWeightMedium);
        _percent = button(self, NSMakeRect(246, 6, 52, 27), @"", self, @selector(restore));
        _percent.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        _percent.toolTip = @"恢复到 100% 并取消静音";
        _speaker = button(self, NSMakeRect(299, 5, 36, 30), @"", self, @selector(toggle));
        _speaker.imagePosition = NSImageOnly;
        _slider = [NSSlider sliderWithValue:100 minValue:0 maxValue:100 target:self action:@selector(slide)];
        _slider.frame = NSMakeRect(58, 33, 274, 24);
        _slider.continuous = YES;
        _slider.trackFillColor = NSColor.systemIndigoColor;
        [_slider setAccessibilityLabel:[source.name stringByAppendingString:@"音量"]];
        [self addSubview:_slider];
    }
    return self;
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor.controlBackgroundColor colorWithAlphaComponent:0.68] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, self.bounds.size.width, rowHeight - 6)
                                     xRadius:13 yRadius:13] fill];
}

- (void)paint {
    NSInteger volume = _slider.integerValue;
    _percent.title = [NSString stringWithFormat:@"%ld%%", (long)volume];
    _speaker.image = symbol(_failed ? @"arrow.clockwise" : _muted ? @"speaker.slash.fill" :
                            !volume ? @"speaker.fill" : volume < 34 ? @"speaker.wave.1.fill" :
                            volume < 67 ? @"speaker.wave.2.fill" : @"speaker.wave.3.fill");
    _speaker.toolTip = _failed ? @"重试连接" : _muted ? @"取消静音" : @"静音";
    [_speaker setAccessibilityLabel:_speaker.toolTip];
    _speaker.contentTintColor = _failed ? NSColor.systemOrangeColor :
        _muted ? NSColor.systemRedColor : NSColor.systemIndigoColor;
    _slider.alphaValue = _muted || _failed ? 0.46 : 1;
}

- (void)update:(FYSource *)source settings:(NSDictionary *)settings paused:(BOOL)paused {
    _failed = source.problem.length > 0;
    _title.stringValue = _failed ? [NSString stringWithFormat:@"%@ · %@", source.name, source.problem] : source.name;
    _title.toolTip = _failed ? [NSString stringWithFormat:@"%@ · %@", source.name, source.problem] :
        [NSString stringWithFormat:@"%@ · %@", source.name, source.active ? @"正在使用音频" : @"最近播放"];
    _title.textColor = _failed ? NSColor.systemOrangeColor : NSColor.labelColor;
    _muted = [settings[@"muted"] boolValue];
    _slider.integerValue = settings ? [settings[@"volume"] integerValue] : 100;
    _slider.enabled = _speaker.enabled = _percent.enabled = !paused;
    self.alphaValue = paused ? .5 : source.active ? 1 : .72;
    [self paint];
}

- (void)submit {
    _failed = NO;
    [self paint];
    _changed(_key, (unsigned)_slider.integerValue, _muted);
}

- (void)slide { _muted = NO; [self submit]; }
- (void)toggle { if (!_failed) _muted = !_muted; [self submit]; }
- (void)restore { _muted = NO; _slider.integerValue = 100; [self submit]; }
@end

@interface FYApp : NSObject <NSApplicationDelegate>
@end

@implementation FYApp {
    NSStatusItem *_item;
    NSPopover *_popover;
    NSScrollView *_list;
    FYView *_document;
    NSTextField *_device, *_summary, *_empty, *_hint;
    NSImageView *_emptyIcon;
    NSButton *_pause;
    NSBox *_line;
    FYView *_footer;
    NSMutableDictionary<NSString *, FYRow *> *_rows;
    NSMutableDictionary<NSString *, NSDictionary *> *_settings;
    FYMixer *_mixer;
    dispatch_queue_t _audio;
    NSTimer *_timer;
    BOOL _paused, _busy, _again, _quitting;
    NSUInteger _revision;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _audio = dispatch_queue_create("local.fenyin.audio", DISPATCH_QUEUE_SERIAL);
    _mixer = [FYMixer new];
    _rows = [NSMutableDictionary dictionary];
    _settings = [[NSUserDefaults.standardUserDefaults dictionaryForKey:settingsKey] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.image = symbol(@"slider.vertical.3");
    _item.button.toolTip = @"分音 · 应用音量";
    _item.button.target = self;
    _item.button.action = @selector(showPanel);
    [self makePanel];
    __weak FYApp *weakSelf = self;
    dispatch_async(_audio, ^{
        [self->_mixer observeChanges:^{ [weakSelf tick:nil]; }];
    });
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(wake:)
                                                          name:NSWorkspaceDidWakeNotification object:nil];
    [self refresh];
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.85 target:self selector:@selector(tick:)
                                           userInfo:nil repeats:YES];
    [self showPanel];
}

- (void)makePanel {
    _popover = [NSPopover new];
    _popover.behavior = NSPopoverBehaviorTransient;
    _popover.animates = NO;
    NSViewController *vc = [NSViewController new];
    FYView *panel = [[FYView alloc] initWithFrame:NSMakeRect(0, 0, width, 276)];
    vc.view = panel;
    _popover.contentViewController = vc;
    icon(panel, NSMakeRect(14, 12, 44, 44), NSApp.applicationIconImage);
    label(panel, NSMakeRect(63, 14, 190, 23), @"分音", 17, NSFontWeightSemibold);
    _device = label(panel, NSMakeRect(63, 37, 201, 18), @"正在连接…", 12, NSFontWeightRegular);
    _device.textColor = NSColor.secondaryLabelColor;
    _pause = button(panel, NSMakeRect(265, 18, 92, 32), @"暂停调音", self, @selector(pause));
    _pause.image = symbol(@"pause.circle");
    _pause.imagePosition = NSImageLeading;
    _pause.contentTintColor = NSColor.systemIndigoColor;
    _pause.toolTip = @"暂时恢复所有应用的原声，保留音量设置";
    _summary = label(panel, NSMakeRect(19, 68, width-38, 18), @"应用音量", 12, NSFontWeightSemibold);
    _summary.textColor = NSColor.secondaryLabelColor;
    _list = [[NSScrollView alloc] initWithFrame:NSMakeRect(14, 94, width-28, 130)];
    _list.drawsBackground = NO;
    _list.hasVerticalScroller = YES;
    _list.autohidesScrollers = YES;
    _list.scrollerStyle = NSScrollerStyleOverlay;
    _document = [[FYView alloc] initWithFrame:NSMakeRect(0, 0, width-28, 130)];
    _list.documentView = _document;
    [panel addSubview:_list];
    _emptyIcon = icon(panel, NSMakeRect(width/2-19, 108, 38, 38), symbol(@"waveform"));
    _emptyIcon.contentTintColor = NSColor.systemIndigoColor;
    _empty = label(panel, NSMakeRect(10, 158, width-20, 21), @"正在查找应用…", 14, NSFontWeightMedium);
    _hint = label(panel, NSMakeRect(10, 182, width-20, 20), @"播放音乐或视频后，应用会出现在这里", 12, NSFontWeightRegular);
    _hint.textColor = NSColor.secondaryLabelColor;
    _empty.alignment = _hint.alignment = NSTextAlignmentCenter;
    _footer = [[FYView alloc] initWithFrame:NSMakeRect(0, 224, width, 52)];
    [panel addSubview:_footer];
    _line = [[NSBox alloc] initWithFrame:NSMakeRect(16, 1, width-32, 1)];
    _line.boxType = NSBoxSeparator;
    [_footer addSubview:_line];
    NSButton *help = button(_footer, NSMakeRect(12, 10, 101, 30), @"权限与帮助", self, @selector(help));
    help.image = symbol(@"questionmark.circle");
    help.imagePosition = NSImageLeading;
    button(_footer, NSMakeRect(221, 10, 78, 30), @"全部还原", self, @selector(clear));
    button(_footer, NSMakeRect(304, 10, 51, 30), @"退出", NSApp, @selector(terminate:));
}

- (void)showPanel {
    if (_popover.shown) { [_popover performClose:nil]; return; }
    [self refresh];
    [NSApp activate];
    [_popover showRelativeToRect:_item.button.bounds ofView:_item.button preferredEdge:NSRectEdgeMinY];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!_popover.shown) [self showPanel];
    return YES;
}

- (void)display:(FYScan *)scan {
    _device.stringValue = scan.output;
    _device.toolTip = scan.output;
    NSUInteger count = scan.sources.count;
    CGFloat h = count ? MIN(count, 5) * rowHeight : 130;
    _emptyIcon.hidden = _empty.hidden = _hint.hidden = count > 0;
    _list.hidden = count == 0;
    _empty.stringValue = scan.problem ?: @"还没有应用在播放";
    _hint.stringValue = scan.problem ? @"连接后会自动重试" : @"播放音乐或视频后，应用会出现在这里";
    _list.frame = NSMakeRect(14, 94, width-28, h);
    _document.frame = NSMakeRect(0, 0, width-28, count * rowHeight);
    _footer.frame = NSMakeRect(0, 94+h, width, 52);
    _popover.contentSize = NSMakeSize(width, 146+h);
    NSMutableSet *removed = [NSMutableSet setWithArray:_rows.allKeys];
    NSUInteger i = 0;
    BOOL failed = NO;
    for (FYSource *s in scan.sources) {
        [removed removeObject:s.key];
        FYRow *row = _rows[s.key];
        if (!row) {
            row = [[FYRow alloc] initWithSource:s];
            __weak FYApp *weakSelf = self;
            row.changed = ^(NSString *key, unsigned volume, BOOL muted) {
                [weakSelf set:key volume:volume muted:muted];
            };
            _rows[s.key] = row;
            [_document addSubview:row];
        }
        [row setFrameOrigin:NSMakePoint(0, (CGFloat)i++ * rowHeight)];
        [row update:s settings:_settings[s.key] paused:_paused];
        failed |= row.failed;
    }
    for (NSString *key in removed) {
        [_rows[key] removeFromSuperview];
        [_rows removeObjectForKey:key];
    }
    _summary.stringValue = _paused ? @"已暂停 · 所有应用使用原声" :
        failed ? @"部分设置未生效 · 点击重试或查看权限" :
        count ? [NSString stringWithFormat:@"应用音量  ·  %lu", (unsigned long)count] : @"应用音量";
    _summary.textColor = failed ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
}

- (void)wake:(NSNotification *)note {
    dispatch_async(_audio, ^{ [self->_mixer reset]; });
    [self refresh];
}

- (void)tick:(NSTimer *)timer {
    if (_popover.shown || (_settings.count && !_paused)) [self refresh];
}

- (void)refresh {
    if (_quitting) return;
    if (_busy) { _again = YES; return; }
    _busy = YES;
    NSUInteger revision = _revision;
    NSMutableDictionary *levels = [NSMutableDictionary dictionary];
    if (!_paused) {
        for (NSString *key in _settings) {
            NSDictionary *value = _settings[key];
            levels[key] = @(FYLevel([value[@"volume"] unsignedIntValue], [value[@"muted"] boolValue]));
        }
    }
    dispatch_async(_audio, ^{
        FYScan *scan = [self->_mixer scan:levels];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (self->_quitting) return;
            if (self->_revision == revision) [self display:scan];
            if (self->_again) { self->_again = NO; [self refresh]; }
        });
    });
}

- (void)set:(NSString *)key volume:(unsigned)volume muted:(BOOL)muted {
    if (_paused) return;
    ++_revision;
    unsigned level = FYLevel(volume, muted);
    BOOL initial = !_settings[key];
    if (level == 100) [_settings removeObjectForKey:key];
    else _settings[key] = @{@"volume": @(volume), @"muted": @(muted)};
    [self save];
    dispatch_async(_audio, ^{ [self->_mixer adjust:key level:level]; });
    if (initial || level == 100) [self refresh];
}

- (void)save {
    NSMutableDictionary *persistent = [_settings mutableCopy];
    for (NSString *key in _settings) {
        if ([key hasPrefix:@"pid:"]) [persistent removeObjectForKey:key];
    }
    [NSUserDefaults.standardUserDefaults setObject:persistent forKey:settingsKey];
}

- (void)pause {
    _paused = !_paused;
    ++_revision;
    _pause.title = _paused ? @"继续调音" : @"暂停调音";
    _pause.image = symbol(_paused ? @"play.circle.fill" : @"pause.circle");
    _item.button.image = symbol(_paused ? @"pause.circle" : @"slider.vertical.3");
    if (_paused) dispatch_async(_audio, ^{ [self->_mixer reset]; });
    [self refresh];
}

- (void)clear {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"还原所有应用的音量？";
    alert.informativeText = @"将清除分音记住的音量和静音设置，包括当前没有播放的应用。";
    [alert addButtonWithTitle:@"取消"];
    [alert addButtonWithTitle:@"全部还原"];
    if ([alert runModal] != NSAlertSecondButtonReturn) return;
    ++_revision;
    [_settings removeAllObjects];
    [self save];
    dispatch_async(_audio, ^{ [self->_mixer reset]; });
    [self refresh];
}

- (void)help {
    [_popover performClose:nil];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"分音 · 使用帮助";
    alert.informativeText = @"先在应用里播放声音。拖动滑块调音，点喇叭静音，点百分比恢复原声。\n\n首次调音时，请允许录制系统音频。分音只在本机实时调整声音，不保存或上传音频。\n\n若没有声音，请先暂停调音，再到「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」检查分音的权限，授权后重新打开分音。\n\n仅支持默认输出上的普通单声道或立体声。部分受保护的音频无法调节。";
    [alert addButtonWithTitle:@"完成"];
    [alert addButtonWithTitle:@"打开隐私设置"];
    if ([alert runModal] == NSAlertSecondButtonReturn)
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}

- (void)applicationWillTerminate:(NSNotification *)note {
    _quitting = YES;
    [_timer invalidate];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    dispatch_sync(_audio, ^{ [self->_mixer shutdown]; });
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) FYApp *delegate = [FYApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
