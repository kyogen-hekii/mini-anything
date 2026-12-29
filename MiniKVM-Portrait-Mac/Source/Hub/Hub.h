#import <Cocoa/Cocoa.h>
@interface MKHub : NSObject
- (NSArray<NSDictionary *> *)choices; // synchronous local AX/CG list of allowed standard windows ONLY. each dict keys role NSNumber 1 Rex,2 Chrome,3 Claude, title NSString, pid NSNumber, wid NSNumber. selectable. no prompts.
- (void)begin:(NSDictionary *)choice screen:(NSScreen *)screen frame:(void (^)(CGImageRef portrait, NSString *quality))frame error:(void (^)(NSString *message))error; // async, borrowed upright 1440x1976 image, first frame when ready. screen = layout target (physical or virtual).
- (BOOL)input:(NSString *)action x:(int)x y:(int)y; // validated portrait pixel from link. "tap","right","up","down","fastUp","fastDown","flow0".."flow15". up=read earlier, scroll CG positive. flow0-7=read later, flow8-15=read earlier, by 12,24,48,80,128,192,288,432 portrait pixels; a train of them is one even motion. x,y top left. return NO for unsafe, no-op. no global mouse warp.
@property (readonly, copy) NSString *scrollStatus; // short Japanese result of the last scroll action: 拒否, 送信待ち, 送信中, 中断 or 送信済み. nil before the first. posted never means moved. no coordinates or titles.
- (void)stop; // sync restore moved target only, stop capture, suppress callbacks
@end
