#import <Foundation/Foundation.h>

@interface FYSource : NSObject
@property(copy) NSString *key, *name, *problem;
@property(copy) NSURL *url;
@property BOOL active;
@end

@interface FYScan : NSObject
@property(copy) NSArray<FYSource *> *sources;
@property(copy) NSString *output, *problem;
@end

// Confine all operations to one serial queue, independent of the UI and audio threads.
@interface FYMixer : NSObject
- (void)observeChanges:(dispatch_block_t)changed;
- (void)shutdown;
- (FYScan *)scan:(NSDictionary<NSString *, NSNumber *> *)levels;
- (void)adjust:(NSString *)key level:(unsigned)level;
- (void)reset;
@end
