// Hub / Link が未完成の時の代役 (build.command MK_STUB=1)。窓の取得も操作もしない。
#import <Cocoa/Cocoa.h>
#if MK_STUB_HUB
#if __has_include("../Hub/Hub.h")
#import "../Hub/Hub.h"
#else
@interface MKHub : NSObject
@end
#endif
@implementation MKHub
- (NSArray<NSDictionary *> *)choices { return @[]; }
- (void)begin:(NSDictionary *)c screen:(NSScreen *)s frame:(void (^)(CGImageRef, NSString *))f error:(void (^)(NSString *))e {
    dispatch_async(dispatch_get_main_queue(), ^{ e(@"Hubを含まない確認用ビルドです。"); });
}
- (BOOL)input:(NSString *)a x:(int)x y:(int)y { return NO; }
- (void)stop {}
@end
#endif
#if MK_STUB_LINK
#if __has_include("../Link/Link.h")
#import "../Link/Link.h"
#else
@interface MKLink : NSObject
@end
#endif
@implementation MKLink
- (BOOL)start:(void (^)(NSString *, int, int))h { return NO; }
- (void)setRole:(int)r {}
- (void)stop {}
@end
#endif
