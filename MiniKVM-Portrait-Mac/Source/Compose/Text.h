#import <Foundation/Foundation.h>

// Reassembles one explicit text transfer: 10 begin, 11 symbol, 12 finish. Main thread only.
// Produces no input events and keeps nothing after success, failure or reset.
@interface MKText : NSObject
// Call on stop, on role change and whenever the link is torn down.
- (void)reset;
// Feed every decoded packet, whatever its op: anything but 10..12 discards a partial transfer.
// Returns nil except for the finish packet of a complete, verified transfer.
- (NSString *)take:(int)op x:(int)x y:(int)y role:(int)role time:(double)monotonicSeconds;
@end
