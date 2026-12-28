#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
@interface VPDisplay : NSObject
- (void)start:(void (^)(NSScreen * _Nullable screen, NSError * _Nullable error))completion;
- (void)beginCaptureOfWindow:(NSWindow *)window frame:(void (^)(CGImageRef image))frame error:(void (^)(NSError *error))error;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
