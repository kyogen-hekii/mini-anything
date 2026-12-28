// Manual integration test for ../Engine/VPDisplay.m. Run through real.command.
// Exit: 0 PASS (true 2x and live capture), 1 FAIL, 3 hard timeout,
// 2 PARTIAL (macOS gave only the 1x fallback, or capture skipped for lack of permission before macOS 14.4).
// --self-test checks the pattern, analyzer and 1x layout offscreen: no display, window or capture.
#import "../Engine/VPDisplayFallback.h"

enum { W = 1440, H = 1976 };
// From 14.4 the engine lists only this process's windows, which needs no preflight.
static BOOL needsPreflight(void) { if (@available(macOS 14.4, *)) return NO; return YES; }
static FILE *resultFile;
static int failures;

static void out(NSString *format, ...) {
    va_list args; va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args]; va_end(args);
    printf("%s\n", line.UTF8String); fflush(stdout);
    if (resultFile) { fprintf(resultFile, "%s\n", line.UTF8String); fflush(resultFile); }
}
static BOOL check(BOOL ok, NSString *name) {
    if (!ok) failures++;
    out(@"%@ %@", ok ? @"PASS" : @"FAIL", name); return ok;
}
static void after(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
// One comparable row per online display. Read-only queries.
static NSDictionary<NSNumber *, NSString *> *displays(void) {
    CGDirectDisplayID ids[32]; uint32_t n = 0; NSMutableDictionary *rows = [NSMutableDictionary new];
    if (CGGetOnlineDisplayList(32, ids, &n) != kCGErrorSuccess) return rows;
    for (uint32_t i = 0; i < n; i++) {
        CGDisplayModeRef m = CGDisplayCopyDisplayMode(ids[i]);
        NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(ids[i], NULL));
        rows[@(ids[i])] = [NSString stringWithFormat:@"bounds=%@ pt=%zux%zu px=%zux%zu hz=%.0f rot=%.0f mirror=%u main=%u modes=%lu",
            NSStringFromRect(CGDisplayBounds(ids[i])), m ? CGDisplayModeGetWidth(m) : 0, m ? CGDisplayModeGetHeight(m) : 0,
            m ? CGDisplayModeGetPixelWidth(m) : 0, m ? CGDisplayModeGetPixelHeight(m) : 0, m ? CGDisplayModeGetRefreshRate(m) : 0,
            CGDisplayRotation(ids[i]), CGDisplayIsInMirrorSet(ids[i]), CGDisplayIsMain(ids[i]), (unsigned long)modes.count];
        if (m) CGDisplayModeRelease(m);
    }
    return rows;
}

@interface PatternView : NSView
@property(nonatomic) NSUInteger counter;
@end
@implementation PatternView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    void (^fill)(NSColor *, CGFloat, CGFloat, CGFloat, CGFloat) = ^(NSColor *c, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        [c setFill]; NSRectFill(NSMakeRect(x / 2, y / 2, w / 2, h / 2)); // arguments are device pixels
    };
    NSColor *black = [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:1], *white = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    fill(white, 0, 0, W, H);
    fill([NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1], 0, 0, 160, 160);
    fill([NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1], W - 160, 0, 160, 160);
    fill([NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1], 0, H - 160, 160, 160);
    fill([NSColor colorWithSRGBRed:1 green:1 blue:0 alpha:1], W - 160, H - 160, 160, 160);
    for (int i = 1; i < 640; i += 2) fill(black, 400 + i, 400, 1, 100); // 1 px columns
    for (int i = 1; i < 100; i += 2) fill(black, 400, 560 + i, 640, 1); // 1 px rows
    for (int i = 0; i < 8; i++) fill((self.counter >> i) & 1 ? white : black, 400 + i * 80, 1200, 80, 60); // machine-readable
    NSString *text = [NSString stringWithFormat:@"%04lu", (unsigned long)self.counter];
    NSDictionary *style = @{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:80 weight:NSFontWeightBold], NSForegroundColorAttributeName: black};
    NSSize size = [text sizeWithAttributes:style];
    [text drawAtPoint:NSMakePoint((720 - size.width) / 2, (988 - size.height) / 2) withAttributes:style];
}
@end
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (NSRect)constrainFrameRect:(NSRect)r toScreen:(NSScreen *)s { (void)s; return r; }
- (BOOL)canBecomeKeyWindow { return NO; }
@end

// nil when size, orientation, edges and the unscaled 1 px pattern are all exact.
static NSString *analyze(CGImageRef image, NSUInteger *counter) {
    if (!image) return @"no image";
    if (CGImageGetWidth(image) != W || CGImageGetHeight(image) != H)
        return [NSString stringWithFormat:@"size %zux%zu", CGImageGetWidth(image), CGImageGetHeight(image)];
    NSMutableData *data = [NSMutableData dataWithLength:W * H * 4];
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(data.mutableBytes, W, H, 8, W * 4, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(srgb);
    if (!c) return @"no bitmap context";
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextDrawImage(c, CGRectMake(0, 0, W, H), image); CGContextRelease(c);
    const uint8_t *p = data.bytes;
    BOOL (^is)(int, int, int) = ^BOOL(int x, int y, int rgb) { // rgb = 3 bit mask, R is 4
        const uint8_t *q = p + ((size_t)y * W + (size_t)x) * 4;
        for (int i = 0; i < 3; i++) if ((rgb >> (2 - i)) & 1 ? q[i] < 180 : q[i] > 90) return NO;
        return YES;
    };
    for (int inset = 2; inset <= 80; inset += 78) {
        if (!is(inset, inset, 4)) return @"top-left is not red";
        if (!is(W - 1 - inset, inset, 2)) return @"top-right is not green";
        if (!is(inset, H - 1 - inset, 1)) return @"bottom-left is not blue";
        if (!is(W - 1 - inset, H - 1 - inset, 6)) return @"bottom-right is not yellow";
    }
    for (int i = 0; i < 640; i++) if (!is(400 + i, 450, i & 1 ? 0 : 7)) return [NSString stringWithFormat:@"1 px columns broken at %d", i];
    for (int i = 0; i < 100; i++) if (!is(720, 560 + i, i & 1 ? 0 : 7)) return [NSString stringWithFormat:@"1 px rows broken at %d", i];
    *counter = 0;
    for (int i = 0; i < 8; i++) if (is(440 + i * 80, 1230, 7)) *counter |= 1u << i;
    return nil;
}

@interface Test : NSObject <NSApplicationDelegate>
@end
@implementation Test {
    VPDisplay *engine; NSDictionary *before; NSNumber *vid; NSWindow *window; PatternView *view; NSTimer *timer;
    NSMutableSet *seen; NSString *frameError; CFTimeInterval shownAt, analyzedAt;
    BOOL finished, stopped, capturing, skipped, fallback; int starts, frames, badSize, offMain, late;
}
- (NSNumber *)idOf:(NSScreen *)screen { return screen.deviceDescription[@"NSScreenNumber"]; }
- (BOOL)realUnchanged {
    NSMutableDictionary *now = [displays() mutableCopy]; if (vid) [now removeObjectForKey:vid];
    return [now isEqual:before];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note; seen = [NSMutableSet new]; before = displays();
    for (NSNumber *k in before) out(@"BEFORE %@ %@", k, before[k]);
    engine = [NSClassFromString(@"VPDisplay") new];
    if (!check(before.count > 0 && engine, @"display list readable and engine linked")) { [self finish]; return; }
    engine.allowsOneXFallback = YES; // the result is then PARTIAL, never PASS
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(guardScreen) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    after(12, ^{ if (!self->starts && !self->finished) { check(NO, @"start completed within 12 s"); [self finish]; } });
    [engine start:^(NSScreen *screen, NSError *error) {
        BOOL main = NSThread.isMainThread;
        dispatch_async(dispatch_get_main_queue(), ^{ [self started:screen error:error main:main]; });
    }];
}
- (void)started:(NSScreen *)screen error:(NSError *)error main:(BOOL)main {
    if (stopped) { late++; return; }
    check(++starts == 1 && main, @"start completion once, on main thread");
    if (starts > 1) return;
    vid = [self idOf:screen];
    BOOL ok = vid && !error && !before[vid];
    if (!ok) vid = nil;
    if (!check(ok, [NSString stringWithFormat:@"new virtual display (%@)", error ?: @"no error"])) { [self finish]; return; }
    after(0.7, ^{ [self show]; }); // let the display configuration settle
}
- (void)show {
    if (finished) return;
    NSDictionary *now = displays(); out(@"VIRTUAL %@ %@", vid, now[vid]);
    NSScreen *screen = nil; for (NSScreen *s in NSScreen.screens) if ([[self idOf:s] isEqual:vid]) screen = s;
    CGDirectDisplayID d = vid.unsignedIntValue; int start = failures;
    check(now.count == before.count + 1 && now[vid], @"exactly one display added");
    check([self realUnchanged], @"real displays unchanged while virtual exists");
    fallback = engine.usingOneXFallback; int scale = fallback ? 1 : 2; NSString *label = engine.scaleLabel;
    out(@"ENGINE scale %d, label: %@", scale, label);
    if (fallback) out(@"NOTE TRUE HIDPI NOT REACHED: macOS gave 1440x1976 pt at 1x, testing the 1x fallback");
    check([label containsString:@"HiDPIではありません"] == fallback, @"engine label names the real scale");
    check(screen && NSEqualSizes(screen.frame.size, NSMakeSize(W / scale, H / scale)) && screen.backingScaleFactor == scale,
        [NSString stringWithFormat:@"screen %dx%d pt at %dx", W / scale, H / scale, scale]);
    check([now[vid] containsString:[NSString stringWithFormat:@" pt=%dx%d px=1440x1976 ", W / scale, H / scale]], @"mode 1440x1976 px");
    check(CGDisplayRotation(d) == 0 && !CGDisplayIsInMirrorSet(d) && !CGDisplayIsMain(d), @"portrait, not rotated, mirrored or main");
    if (failures != start) { [self finish]; return; } // never show a window on a doubtful target
    window = [[TestWindow alloc] initWithContentRect:screen.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO; window.opaque = YES; window.hasShadow = NO; window.ignoresMouseEvents = YES;
    window.animationBehavior = NSWindowAnimationBehaviorNone; window.level = NSMainMenuWindowLevel + 1;
    window.collectionBehavior = NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
    view = [[PatternView alloc] initWithFrame:(NSRect){NSZeroPoint, screen.frame.size}]; window.contentView = view;
    if (!check(NSEqualRects(window.frame, screen.frame), @"window frame equals virtual screen")) { [self finish]; return; }
    [engine prepareContentView:view]; // does nothing at 2x
    if (!check(NSEqualSizes(view.bounds.size, NSMakeSize(720, 988)) && NSEqualSizes(view.frame.size, screen.frame.size),
        @"content laid out in 720x988 units over the whole screen")) { [self finish]; return; }
    [window orderFrontRegardless]; shownAt = CACurrentMediaTime();
    timer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    after(0.3, ^{ [self capture]; });
}
- (BOOL)guardScreen { // if the virtual display vanishes, macOS would move the window to a real one
    if (finished || !window) return YES;
    if (CGDisplayIsOnline(vid.unsignedIntValue) && [[self idOf:window.screen] isEqual:vid]) return YES;
    [window orderOut:nil]; check(NO, @"window stayed on virtual display"); [self finish]; return NO;
}
- (void)capture {
    if (finished || ![self guardScreen]) return;
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds]; NSUInteger value = 0;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSString *problem = analyze(rep.CGImage, &value);
    check(!problem && value == (view.counter & 255), [NSString stringWithFormat:@"window backing drawing exact (%@)", problem ?: @"ok"]);
    if (needsPreflight() && !CGPreflightScreenCaptureAccess()) { skipped = YES; out(@"SKIP own-window capture: no Screen Recording permission, not requested"); return; }
    capturing = YES;
    [engine beginCaptureOfWindow:window frame:^(CGImageRef image) { [self frame:image]; } error:^(NSError *error) {
        BOOL main = NSThread.isMainThread;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->stopped) { self->late++; return; }
            check(NO, [NSString stringWithFormat:@"capture error (main=%d) %@", main, error]); [self finish];
        });
    }];
}
- (void)frame:(CGImageRef)image { // the image is only borrowed: analyze it here
    if (!NSThread.isMainThread) { offMain++; return; }
    if (stopped) { late++; return; }
    frames++;
    if (!image || CGImageGetWidth(image) != W || CGImageGetHeight(image) != H) badSize++;
    CFTimeInterval now = CACurrentMediaTime(); if (now - analyzedAt < 0.08) return;
    analyzedAt = now; NSUInteger value = 0; frameError = analyze(image, &value);
    if (!frameError) [seen addObject:@(value)];
}
- (void)tick {
    if (![self guardScreen]) return;
    view.counter++; view.needsDisplay = YES;
    CFTimeInterval shown = CACurrentMediaTime() - shownAt;
    if ((shown >= 1.8 && (skipped || seen.count >= 3)) || shown > 10) [self finish]; // engine reports its own error at 8 s
}
- (void)finish {
    if (finished) return;
    finished = YES; [timer invalidate]; timer = nil;
    if (vid) check([self realUnchanged], @"real displays unchanged before stop");
    if (capturing) check(frames > 0 && !badSize && !offMain && !frameError && seen.count >= 3,
        [NSString stringWithFormat:@"live own-window frames exact: frames=%d counters=%lu badSize=%d offMain=%d last=%@", frames, (unsigned long)seen.count, badSize, offMain, frameError ?: @"ok"]);
    [window orderOut:nil]; [window close]; window = nil; view = nil; // window first, then display
    [engine stop]; stopped = YES; engine = nil;
    [self waitRelease:CACurrentMediaTime()];
}
- (void)waitRelease:(CFTimeInterval)since {
    CFTimeInterval waited = CACurrentMediaTime() - since; NSDictionary *now = displays();
    if (waited < 0.6 || (![now isEqual:before] && waited < 6)) { after(0.1, ^{ [self waitRelease:since]; }); return; }
    for (NSNumber *k in now) out(@"AFTER %@ %@", k, now[k]);
    check([now isEqual:before], [NSString stringWithFormat:@"virtual released, displays and mode counts restored (%lu -> %lu)", (unsigned long)before.count, (unsigned long)now.count]);
    check(!late, @"no callbacks after stop"); 
    BOOL visible = NO; for (NSWindow *w in NSApp.windows) visible |= w.visible;
    check(!visible, @"no window left");
    NSMutableArray *gaps = [NSMutableArray new];
    if (fallback) [gaps addObject:@"TRUE HIDPI NOT REACHED, 1x fallback tested"];
    if (!capturing) [gaps addObject:@"capture not tested"];
    NSString *partial = gaps.count ? [NSString stringWithFormat:@" (%@)", [gaps componentsJoinedByString:@"; "]] : @"";
    out(@"RESULT %@%@", failures ? @"FAIL" : gaps.count ? @"PARTIAL" : @"PASS", partial);
    exit(failures ? 1 : gaps.count ? 2 : 0);
}
@end

static int selfTest(void) {
    PatternView *v = [[PatternView alloc] initWithFrame:NSMakeRect(0, 0, 720, 988)]; v.counter = 165;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:W pixelsHigh:H bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = v.bounds.size; [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    NSUInteger value = 0; NSString *problem = analyze(rep.CGImage, &value);
    check(!problem && value == 165, [NSString stringWithFormat:@"exact pattern accepted (%@, counter %lu)", problem ?: @"ok", (unsigned long)value]);
    CGAffineTransform bad[] = {{-1, 0, 0, -1, W, H}, {-1, 0, 0, 1, W, 0}, {1, 0, 0, -1, 0, H}, {1, 0, 0, 1, 1, 0}, {(W - 4.0) / W, 0, 0, 1, 0, 0}};
    NSArray *names = @[@"rotated 180", @"mirrored", @"flipped", @"shifted 1 px", @"rescaled 4 px"];
    for (NSUInteger i = 0; i < names.count; i++) {
        CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(NULL, W, H, 8, W * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(rgb);
        CGContextConcatCTM(c, bad[i]); CGContextDrawImage(c, CGRectMake(0, 0, W, H), rep.CGImage);
        CGImageRef image = CGBitmapContextCreateImage(c); problem = analyze(image, &value);
        check(problem != nil, [NSString stringWithFormat:@"%@ rejected (%@)", names[i], problem]);
        CGImageRelease(image); CGContextRelease(c);
    }
    // 1x fallback layout, using the engine's own prepareContentView. The engine is never started: its state is
    // set by key, so no display is created.
    VPDisplay *e = [NSClassFromString(@"VPDisplay") new];
    check(!e.allowsOneXFallback && !e.usingOneXFallback, @"1x fallback is off by default");
    [e setValue:@YES forKey:@"ready"];
    PatternView *two = [[PatternView alloc] initWithFrame:NSMakeRect(0, 0, 720, 988)]; [e prepareContentView:two];
    check(!e.usingOneXFallback && NSEqualSizes(two.bounds.size, two.frame.size), @"2x: prepareContentView changes nothing");
    [e setValue:@1 forKey:@"scale"];
    PatternView *one = [[PatternView alloc] initWithFrame:NSMakeRect(0, 0, W, H)]; one.counter = 90;
    NSString *(^drawn)(NSUInteger *) = ^NSString *(NSUInteger *count) { // same calls as the live test
        NSBitmapImageRep *r = [one bitmapImageRepForCachingDisplayInRect:one.bounds];
        [one cacheDisplayInRect:one.bounds toBitmapImageRep:r]; return analyze(r.CGImage, count);
    };
    problem = drawn(&value); check(problem != nil, [NSString stringWithFormat:@"1x without prepareContentView rejected (%@)", problem]);
    [e prepareContentView:one];
    check(e.usingOneXFallback && [e.scaleLabel containsString:@"HiDPIではありません"], @"1x: engine label says not HiDPI");
    check(NSEqualSizes(one.bounds.size, NSMakeSize(720, 988)) && NSEqualSizes(one.frame.size, NSMakeSize(W, H)), @"1x: 720x988 units over 1440x1976 pt");
    problem = drawn(&value);
    check(!problem && value == 90, [NSString stringWithFormat:@"1x: exact pattern in 1440x1976 px (%@, counter %lu)", problem ?: @"ok", (unsigned long)value]);
    out(@"INFO capture preflight on this macOS: %@", needsPreflight() ? @"required (before 14.4)" : @"not used (14.4 or later)");
    out(@"RESULT self-test %@", failures ? @"FAIL" : @"PASS"); return failures ? 1 : 0;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--self-test")) return selfTest();
        if (argc > 1) resultFile = fopen(argv[1], "w");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            out(@"RESULT FAIL hard timeout 40 s"); _exit(3); // process exit removes the window and display
        });
        NSApplication *app = NSApplication.sharedApplication; static Test *test; test = [Test new];
        app.delegate = test; [app setActivationPolicy:NSApplicationActivationPolicyAccessory]; [app run];
    }
    return 1;
}
