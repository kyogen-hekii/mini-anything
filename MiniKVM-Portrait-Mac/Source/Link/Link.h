#import <Cocoa/Cocoa.h>
@interface MKLink : NSObject
- (BOOL)start:(void (^)(NSString *action,int x,int y))handler; // register while overlay active only, NO on failure. handler main. actions as Hub ("flow0".."flow15" included) plus "rex","web","claude","stop".
// "padKey": one key press, x = 1 left, 2 down, 3 up, 4 right, 5 Backspace, 6 ForwardDelete, 7 Return, 8 Esc, 9 Tab, 10 Haas toggle, 11 Haas cancel. y is always 1446, not a position.
- (void)setRole:(int)role; // 0 during transitions rejects actions except stop; positive when ready, resets parser
- (void)stop;
// YES between start and stop when the optional C key is registered too. NO: the peer must keep using the old scroll actions.
@property (nonatomic, readonly) BOOL flowAvailable;
// This session only, back to 0 on start and stop. Bare counts: nothing about which key or what a packet said.
@property (nonatomic, readonly) NSUInteger downCount;   // every registered key down, Q and C included
@property (nonatomic, readonly) NSUInteger packetCount; // packets the parser found valid, before the role is checked
@end
