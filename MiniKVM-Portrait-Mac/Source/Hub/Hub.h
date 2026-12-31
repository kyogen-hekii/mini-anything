#import <Cocoa/Cocoa.h>
@interface MKHub : NSObject
- (NSArray<NSDictionary *> *)choices; // synchronous local AX/CG list of allowed standard windows ONLY. each dict keys role NSNumber 1 Rex,2 Chrome,3 Claude, title NSString, pid NSNumber, wid NSNumber. selectable. no prompts.
- (void)begin:(NSDictionary *)choice screen:(NSScreen *)screen frame:(void (^)(CGImageRef portrait, NSString *quality))frame error:(void (^)(NSString *message))error; // async, borrowed upright 1440x1976 image, first frame when ready. screen = layout target (physical or virtual).
- (BOOL)input:(NSString *)action x:(int)x y:(int)y; // validated portrait pixel from link. "tap","right","up","down","fastUp","fastDown","flow0".."flow15","hflow0".."hflow15". up=read earlier, scroll CG positive. flow0-7=read later, flow8-15=read earlier, by 12,24,48,80,128,192,288,432 portrait pixels; a train of them is one even motion. hflow the same sideways: 0-7 show what is further right, 8-15 further left. x,y top left. return NO for unsafe, no-op. no global mouse warp.
// input:@"padKey" x:1..18 y:1446 only. 1 left 2 down 3 up 4 right 5 backspace 6 forward delete 7 return 8 esc 9 tab, 10 Haas toggle, 11 Haas cancel, 12 cmd+C 13 cmd+V 14 cmd+X 15 cmd+A 16 cmd+Z, 17 cmd+shift+minus (zoom in) 18 cmd+minus (zoom out).
// 1..9, 12..16: YES = accepted: goes out once when the chord modifiers are up, within 0.5 s, or never. Keys tapped quickly go out in order. Any role, no text field needed.
// input:@"padBurst" x:(a<<8)|(b<<4)|c y:1446 only. 1 to 3 keys in this order, a 1..6, b and c 0..6 as above, 0 only for places left out at the end. b without the +8 of the packet.
// YES = all accepted, NO = none. Then as single padKeys 1..6, in one order with them. At most 8 keys wait: one more, or any other bad request, drops them all.
// 10, 11: YES = accepted: handed over once, as soon as the modifiers are up and after 0.3 s even if they are not, or never. 10 needs the target in front with the focus and nothing protected. 11 works wherever the focus is.
@property (nonatomic, copy) void (^haasReply)(int code); // main thread, asynchronous, exactly once per accepted 10 or 11: 1 handed to the Haas CLI (not proof of recording), 2 Haas not running, 3 refused for another reason, 4 launch failed, 5 target not in front or moved, 6 secure input, protected field, dialog or lock, 7 busy or double tap. never after NO, never after stop or an error.
@property (nonatomic, readonly) int lastHaasRefusal; // main thread, right after input: returned NO for 10 or 11: 5, 6 or 7 as above, 3 for anything else. 0 after YES.
@property (readonly, copy) NSString *scrollStatus; // short Japanese result of the last scroll action: 拒否, 送信待ち, 送信中, 中断 or 送信済み. nil before the first. posted never means moved. no coordinates or titles.
- (void)stop; // sync restore moved target only, stop capture, suppress callbacks
@end
