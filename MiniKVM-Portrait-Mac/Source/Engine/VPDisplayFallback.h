// Optional addition to the fixed VPDisplay.h interface. Without it nothing changes: anything but true 2x is an error.
#import "VPDisplay.h"
NS_ASSUME_NONNULL_BEGIN
@interface VPDisplay (OneXFallback)
/// Set before start:. Default NO. When YES and macOS gives the display 1440x1976 pt at 1x instead of
/// 720x988 pt at 2x, start succeeds with that 1x NSScreen (frame 1440x1976 pt).
@property(nonatomic) BOOL allowsOneXFallback;
/// Valid once start: has succeeded. YES means the screen is NOT HiDPI; tell the user (see scaleLabel).
@property(nonatomic, readonly) BOOL usingOneXFallback;
/// Japanese text naming the real mode in use, for display on screen.
@property(nonatomic, readonly) NSString *scaleLabel;
/// Call once, after the window has its final frame (= screen.frame). In the fallback the view keeps its
/// 1440x1976 px but is laid out and drawn in 720x988 units; otherwise this does nothing.
/// Only this app's own drawing gains detail. Hand-made CALayers must set contentsScale = 2 themselves.
- (void)prepareContentView:(NSView *)view;
@end
NS_ASSUME_NONNULL_END
