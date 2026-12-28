#import <Cocoa/Cocoa.h>
@interface MKLink : NSObject
- (BOOL)start:(void (^)(NSString *action,int x,int y))handler; // register while overlay active only, NO on failure. handler main. actions as Hub plus "rex","web","claude","stop".
- (void)setRole:(int)role; // 0 during transitions rejects actions except stop; positive when ready, resets parser
- (void)stop;
@end
