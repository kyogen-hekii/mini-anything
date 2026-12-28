// Engine 未完成時の動作確認用。ライブは必ずエラーになり、模擬だけ使える。
#import "../Engine/VPDisplay.h"
@implementation VPDisplay { BOOL _stopped; }
- (void)start:(void (^)(NSScreen *, NSError *))done {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_stopped) done(nil, [NSError errorWithDomain:@"VPStub" code:1 userInfo:@{NSLocalizedDescriptionKey: @"仮想画面エンジンを含まないビルドです。"}]);
    });
}
- (void)beginCaptureOfWindow:(NSWindow *)w frame:(void (^)(CGImageRef))f error:(void (^)(NSError *))e {}
- (void)stop { _stopped = YES; }
@end
