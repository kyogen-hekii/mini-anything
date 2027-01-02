#import <Cocoa/Cocoa.h>
@interface MKLink : NSObject
- (BOOL)start:(void (^)(NSString *action,int x,int y))handler; // register while overlay active only, NO on failure. handler main. actions as Hub ("flow0".."flow15" and "hflow0".."hflow15" included) plus "rex","web","claude","stop".
// "padKey": one key press, x = 1 left, 2 down, 3 up, 4 right, 5 Backspace, 6 ForwardDelete, 7 Return, 8 Esc, 9 Tab, 10 Haas toggle, 11 Haas cancel,
// 12 Cmd+C, 13 Cmd+V, 14 Cmd+X, 15 Cmd+A, 16 Cmd+Z, 17 Cmd+Shift+Minus (zoom in), 18 Cmd+Minus (zoom out). y is always 1446, not a position.
// "padBurst": one to three key presses in order, a then b then c. x = a<<8 | b<<4 | c, each 1..6 as in padKey, b and c 0 = none. y is always 1446.
- (void)setRole:(int)role; // 0 during transitions rejects actions except stop; positive when ready, resets parser
- (void)stop;
// YES between start and stop when the optional C key is registered too. NO: the peer must keep using the old scroll actions and single padKey packets.
@property (nonatomic, readonly) BOOL flowAvailable;
// This session only, back to 0 on start and stop. Bare counts: nothing about which key or what a packet said.
@property (nonatomic, readonly) NSUInteger downCount;   // every registered key down, Q and C included
@property (nonatomic, readonly) NSUInteger packetCount; // packets the parser found valid, before the role is checked
@end
