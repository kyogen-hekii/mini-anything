#define VP_TESTING 1
#import "main.m"
#import "../Engine/VPInternal.h" // 1倍時の配置は Engine の実物 VPScaleView で確かめる
static int gFail, gPass;
#define OK(c, ...) do { if (c) gPass++; else { gFail++; fprintf(stderr, "NG %d: %s", __LINE__, #c); fprintf(stderr, " " __VA_ARGS__); fputc('\n', stderr); } } while (0)

// ---- VPDisplay の代役: 呼び出し順を記録し、映像はテストから流す
static NSMutableArray *gLog; static NSScreen *gScreen; static NSError *gErr; static BOOL gHold;
static BOOL gOneX, gNoCat; static NSString *gEnvMsg; static NSArray *gLeft; // 1倍で起動 / 代替表示の無いEngine / ロック等 / 残留ID
static NSString *TEnv(void) { return gEnvMsg; }
static NSString *TSupport(void) { return nil; }
static NSArray<NSNumber *> *TLab(void) { return gLeft ?: @[]; }
static void (^gFrame)(CGImageRef); static void (^gError)(NSError *); static void (^gLate)(NSScreen *, NSError *);
@implementation VPDisplay { BOOL _allow; }
- (BOOL)respondsToSelector:(SEL)s {
    if (gNoCat && (s == @selector(setAllowsOneXFallback:) || s == @selector(usingOneXFallback) || s == @selector(scaleLabel) || s == @selector(prepareContentView:))) return NO;
    return [super respondsToSelector:s];
}
- (BOOL)allowsOneXFallback { return _allow; }
- (void)setAllowsOneXFallback:(BOOL)a { OK(![gLog.lastObject isEqual:@"start"]); _allow = a; } // start の前に設定する契約
- (BOOL)usingOneXFallback { return gOneX && _allow; }
- (NSString *)scaleLabel { return self.usingOneXFallback ? @"代替表示：1440×1976（1倍、HiDPIではありません）" : @"720×988（2倍 HiDPI、1440×1976画素）"; }
- (void)prepareContentView:(NSView *)v { if (self.usingOneXFallback) VPScaleView(v); }
- (void)start:(void (^)(NSScreen *, NSError *))d { [gLog addObject:@"start"]; if (gHold) gLate = d; else d(gScreen, gErr); }
- (void)beginCaptureOfWindow:(NSWindow *)w frame:(void (^)(CGImageRef))f error:(void (^)(NSError *))e { [gLog addObject:@"capture"]; gFrame = f; gError = e; }
- (void)stop { [gLog addObject:@"stop"]; }
@end
@interface FakeScreen : NSScreen
@property (nonatomic) NSRect f;
@property (nonatomic) CGFloat s;
@end
@implementation FakeScreen
- (NSRect)frame { return self.f; }
- (CGFloat)backingScaleFactor { return self.s; }
- (NSDictionary *)deviceDescription { return @{@"NSScreenNumber": @4242}; }
@end
@interface Probe : VPDemoView
@property (nonatomic) int asked;
@end
@implementation Probe
- (void)setNeedsDisplay:(BOOL)n { if (n) self.asked++; [super setNeedsDisplay:n]; }
@end
static NSScreen *Fake(double w, double h, double s) { FakeScreen *f = [FakeScreen new]; f.f = NSMakeRect(5000, 0, w, h); f.s = s; return f; }
static NSError *Err(NSString *m) { return [NSError errorWithDomain:@"t" code:1 userInfo:@{NSLocalizedDescriptionKey: m}]; }
static uint32_t *Bytes(CGImageRef i) { // 変換なしで BGRA を取り出す
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i); uint32_t *p = calloc(w * h, 4);
    CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, CGImageGetColorSpace(i), kBGRA);
    CGContextSetBlendMode(c, kCGBlendModeCopy); CGContextDrawImage(c, CGRectMake(0, 0, w, h), i); CGContextRelease(c);
    for (size_t k = 0; k < w * h; k++) p[k] |= 0xFF000000;
    return p;
}
static void Wait(double s, BOOL (^done)(void)) {
    NSDate *t = [NSDate dateWithTimeIntervalSinceNow:s];
    while (!done() && t.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static void PNG(CGImageRef i, NSString *dir, NSString *n) {
    [[[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:n] atomically:YES];
}
static CGImageRef Img(int w, int h) CF_RETURNS_RETAINED {
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, VPSRGB(), kBGRA); CGImageRef i = CGBitmapContextCreateImage(c); CGContextRelease(c); return i;
}

static void geometry(void) {
    // 四隅と中央の期待値は契約の式から手計算した定数
    const int t[5][4] = {{0, 0, 2267, 0}, {1439, 0, 2267, 1439}, {0, 1975, 292, 0}, {1439, 1975, 292, 1439}, {720, 988, 1279, 720}};
    CGPoint uv;
    for (int i = 0; i < 5; i++) {
        CGPoint o = VPToOut(CGPointMake(t[i][0], t[i][1])), b = VPToPortrait(CGPointMake(t[i][2], t[i][3]));
        OK(o.x == t[i][2] && o.y == t[i][3], "%d", i); OK(b.x == t[i][0] && b.y == t[i][1], "%d", i);
        OK(VPHit(CGSizeMake(2560, 1440), YES, CGPointMake(t[i][2] + .5, t[i][3] + .5), &uv) && uv.x == t[i][0] && uv.y == t[i][1], "%d", i);
        OK(VPHit(CGSizeMake(1280, 720), YES, CGPointMake((t[i][2] + .5) / 2, (t[i][3] + .5) / 2), &uv) && uv.x == t[i][0] && uv.y == t[i][1], "%d", i);
        OK(VPHit(CGSizeMake(820, 988), NO, CGPointMake(50 + (t[i][0] + .5) / 2, (t[i][1] + .5) / 2), &uv) && uv.x == t[i][0] && uv.y == t[i][1], "%d", i);
    }
    OK(!VPHit(CGSizeMake(2560, 1440), YES, CGPointMake(291.5, 700), &uv)); OK(!VPHit(CGSizeMake(2560, 1440), YES, CGPointMake(2268.5, 700), &uv));
    OK(!VPHit(CGSizeMake(820, 988), NO, CGPointMake(49, 10), &uv)); OK(!VPHit(CGSizeZero, NO, CGPointZero, &uv));
    OK(VPWheel(0, 5, NO) == 5); OK(VPWheel(9, 5, NO) == 5); OK(VPWheel(8, 1, YES) == -8); OK(VPWheel(0, 5, YES) == 5);
    CGSize q = {2560, 1440};
    OK(VPQualifies(2560, 1440, 1, q, 0, NO)); OK(!VPQualifies(2560, 1440, 1, q, 0, YES)); OK(!VPQualifies(2560, 1440, 1, q, 90, NO));
    OK(!VPQualifies(5120, 2880, 2, q, 0, NO)); OK(!VPQualifies(1920, 1080, 1, CGSizeMake(1920, 1080), 0, NO));
}
static void raster(void) {
    size_t n = (size_t)VPW * VPH; uint32_t *src = malloc(n * 4);
    for (size_t i = 0; i < n; i++) src[i] = 0xFF000000 | (uint32_t)((i * 2654435761u) & 0xFFFFFF); // 奇数倍なので全画素が別の値
    CGDataProviderRef p = CGDataProviderCreateWithData(NULL, src, n * 4, NULL);
    CGImageRef in = CGImageCreate(VPW, VPH, 8, 32, VPW * 4, VPSRGB(), kBGRA, p, NULL, false, kCGRenderingIntentDefault);
    CGImageRef out = VPComposeImage(in, VPSRGB());
    OK(CGImageGetWidth(out) == 2560 && CGImageGetHeight(out) == 1440);
    uint32_t *d = Bytes(out); size_t bad = 0, margin = 0, mark = 0;
    for (int v = 0; v < VPH; v++) for (int u = 0; u < VPW; u++) bad += d[(size_t)u * 2560 + (292 + 1975 - v)] != src[(size_t)v * VPW + u];
    static const uint32_t hex[8] = {0x00FFFF, 0xFF00FF, 0xFFFF00, 0x00FF00, 0x0000FF, 0xFF0000, 0xFFFFFF, 0x00FFFF};
    for (int y = 0; y < 1440; y++) for (int x = 0; x < 2560; x++) {
        if (x >= 292 && x <= 2267) continue;
        uint32_t c = d[(size_t)y * 2560 + x] & 0xFFFFFF;
        if (x >= 96 && x <= 159 && y >= 512 && y < 512 + 8 * 48) mark += c != hex[(y - 512) / 48];
        else margin += c != (kMargin & 0xFFFFFF);
    }
    OK(bad == 0, "不一致 %zu", bad); OK(mark == 0, "%zu", mark); OK(margin == 0, "%zu", margin);
    printf("  全%zu画素の回転一致、マーカー、余白を照合\n", n);
    double t = CACurrentMediaTime(); for (int i = 0; i < 20; i++) CGImageRelease(VPComposeImage(in, VPSRGB()));
    printf("  合成 平均 %.2f ms/枚\n", (CACurrentMediaTime() - t) * 50);
    CGImageRef blank = VPComposeImage(NULL, NULL); OK(blank != NULL); CGImageRelease(blank);
    free(d); CGImageRelease(out); CGImageRelease(in); CGDataProviderRelease(p); free(src);
}
static void demo(NSString *dir) {
    VPModel *m = [VPModel new]; m.mock = YES;
    CGImageRef a = [m newImage]; uint32_t *p = Bytes(a);
#define PX(u, v) (p[(size_t)(v) * VPW + (u)] & 0xFFFFFF)
    OK(CGImageGetWidth(a) == VPW && CGImageGetHeight(a) == VPH);
    OK(PX(0, 0) == 0xFF0000 && PX(15, 15) == 0xFF0000, "%06x", PX(0, 0)); OK(PX(1439, 0) == 0x00FF00); OK(PX(0, 1975) == 0x0000FF); OK(PX(1439, 1975) == 0xFFFF00);
    OK(PX(700, 0) == 0xE0007A && PX(700, 1) != 0xE0007A && PX(700, 1975) == 0xE0007A && PX(0, 900) == 0xE0007A && PX(1439, 900) == 0xE0007A && PX(1, 900) != 0xE0007A);
    int e[3] = {0};
    for (int y = 310; y < 430; y++) for (int x = 50; x < 358; x++) {
        e[0] += PX(x, y) == PX(x + 1, y) || PX(x, y) != PX(x, y + 1);
        e[1] += PX(344 + x, y) != PX(345 + x, y) || PX(344 + x, y) == PX(344 + x, y + 1);
        e[2] += PX(688 + x, y) == PX(689 + x, y) || PX(688 + x, y) == PX(688 + x, y + 1);
    }
    OK(!e[0] && !e[1] && !e[2], "%d %d %d", e[0], e[1], e[2]);
    CGImageRef r = VPComposeImage(a, VPSRGB()); uint32_t *d = Bytes(r);
    OK((d[2267] & 0xFFFFFF) == 0xFF0000 && (d[1439 * 2560 + 2267] & 0xFFFFFF) == 0x00FF00 && (d[292] & 0xFFFFFF) == 0x0000FF && (d[1439 * 2560 + 292] & 0xFFFFFF) == 0xFFFF00);
    PNG(a, dir, @"demo-portrait.png"); PNG(r, dir, @"demo-transport.png"); free(d); CGImageRelease(r);

    // 転送形式の座標からの操作がモデルと画素に反映される
    VPOutputView *o = [[VPOutputView alloc] initWithFrame:NSMakeRect(0, 0, 2560, 1440)]; o.model = m; o.transport = YES;
    CGPoint b = VPToOut(CGPointMake(264, 228));
    OK([o pointer:0 at:b time:1]); OK([o pointer:2 at:b time:1.05]); OK(m.count == 1); OK(m.pointer.x == 264 && m.pointer.y == 228);
    OK(![o pointer:0 at:CGPointMake(120, 600) time:2]); OK(![o pointer:2 at:b time:2.1]); OK(m.count == 1);
    CGImageRef a2 = [m newImage]; uint32_t *p2 = Bytes(a2); size_t btn = 0, below = 0, moved = 0;
    for (int y = 176; y < 280; y++) for (int x = 48; x < 480; x++) btn += p[y * VPW + x] != p2[y * VPW + x];
    for (int y = 512; y < 1880; y++) for (int x = 48; x < 1392; x++) below += p[y * VPW + x] != p2[y * VPW + x];
    OK(btn > 50); OK(below == 0, "%zu", below); free(p2); CGImageRelease(a2);
    // ホイール: 単調に進み、行き過ぎず、目標で止まる
    [m wheel:-400]; double last = 0; int steps = 0; BOOL mono = YES;
    while (m.pos != m.target && steps++ < 300) { [m step:1 / 60.]; mono &= m.pos >= last && m.pos <= 400; last = m.pos; }
    OK(mono && m.pos == 400 && steps > 8 && steps < 120, "steps %d", steps);
    a2 = [m newImage]; p2 = Bytes(a2);
    for (int y = 512; y < 1080; y++) for (int x = 48; x < 1360; x++) moved += p2[y * VPW + x] != p[(y + 800) * VPW + x];
    OK(moved == 0, "800px移動の不一致 %zu", moved); PNG(a2, dir, @"demo-scrolled.png"); free(p2); CGImageRelease(a2);
    [m wheel:1e6]; for (int i = 0; i < 300; i++) [m step:1 / 60.];
    OK(m.pos == 0); [m wheel:-1e6]; for (int i = 0; i < 300; i++) [m step:1 / 60.];
    OK(m.pos == m.maxPos && m.maxPos > 1000);
    b = CGPointMake(1200, 228); [m down:b at:3]; [m up:b at:3.1]; for (int i = 0; i < 300; i++) [m step:1 / 60.];
    OK(m.pos == 0);
    [m down:CGPointMake(700, 1500) at:4]; [m drag:CGPointMake(700, 1300) at:4.02]; OK(m.pos == 100);
    [m up:CGPointMake(700, 1300) at:4.5]; OK(m.pos == 100 && m.target == 100 && m.count == 1);
    b = CGPointMake(720, 228); [m down:b at:5]; [m up:b at:5.1]; OK(m.autoScroll);
    double q = m.pos; for (int i = 0; i < 60; i++) [m step:1 / 60.];
    OK(m.pos > q + 50);
    double t = CACurrentMediaTime(); for (int i = 0; i < 20; i++) CGImageRelease([m newImage]);
    printf("  模擬描画 平均 %.2f ms/枚\n", (CACurrentMediaTime() - t) * 50);
    free(p); CGImageRelease(a);
}
static void session(void) {
    CGImageRef good = Img(VPW, VPH), wrong = Img(VPW, VPH - 1);
    __block int shown = 0, stops = 0; __block BOOL demoOpenAtStop = NO; __block size_t w = 0;
    VPSession *s = [VPSession new]; __weak VPSession *ws = s;
    s.onImage = ^(CGImageRef i) { shown++; w = CGImageGetWidth(i); };
    s.onStop = ^{ stops++; demoOpenAtStop = ws.demo != nil; [gLog addObject:@"outputClosed"]; };
    gScreen = Fake(720, 988, 2);
    [s startLive]; OK(s.state == VPStarting && s.demo && NSEqualSizes(s.demo.frame.size, NSMakeSize(720, 988)) && s.demo.opaque && !s.demo.visible && s.virtualID == 4242);
    [s startLive]; [s startMock]; OK([gLog isEqual:(@[@"start", @"capture"])]);
    gFrame(good); OK(s.state == VPLive && shown == 1 && w == VPW);
    s.transport = YES; Wait(3, ^{ return (BOOL)(shown == 2); }); OK(shown == 2 && w == VOW);
    // 非表示の窓では needsDisplay の読み戻しが当てにならないので、再描画の要求そのものを数える
    { NSWindow *pw = VPBorderless(NSMakeRect(5000, 0, 720, 988)); NSView *pv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 720, 988)]; pw.contentView = pv;
      Wait(0.1, ^{ return NO; }); pv.needsDisplay = YES; printf("  対照: 非表示の窓の素のNSViewは needsDisplay=%d\n", pv.needsDisplay); }
    Probe *pr = [[Probe alloc] initWithFrame:s.demo.contentView.frame]; pr.model = s.model; s.demo.contentView = pr; pr.asked = 0;
    s.model.dirty = YES; [s tick:0.016]; OK(pr.asked == 1 && !s.model.dirty, "%d", pr.asked); [s tick:0.016]; OK(pr.asked == 1, "%d", pr.asked);
    gFrame(good); [s stop:@"x"]; [s stop:@"y"]; // 合成中に停止しても表示しない
    OK(s.state == VPStopped && stops == 1 && demoOpenAtStop && !s.demo && s.virtualID == 0 && [s.message isEqual:@"x"]);
    OK([gLog isEqual:(@[@"start", @"capture", @"outputClosed", @"stop"])], "%s", gLog.description.UTF8String);
    gFrame(good); gError(Err(@"late")); Wait(0.1, ^{ return NO; });
    OK(shown == 2 && [s.message isEqual:@"x"]);
    // 失敗経路: 大きさ違い、取得エラー、開始エラー、想定外の画面、停止後の完了通知、開始待ち超過
    [s startLive]; gFrame(wrong); OK(s.state == VPStopped && [s.message containsString:@"1440×1975"]);
    [s startLive]; gError(Err(@"取得不可")); OK(s.state == VPStopped && [s.message containsString:@"取得不可"]);
    gErr = Err(@"作成不可"); [s startLive]; OK(s.state == VPStopped && [s.message containsString:@"作成不可"] && !s.demo); gErr = nil;
    gScreen = Fake(720, 988, 1); [s startLive]; OK(s.state == VPStopped && [s.message containsString:@"想定と違"]); gScreen = Fake(720, 988, 2);
    gHold = YES; [s startLive]; [s stop:@"z"]; gLate(gScreen, nil); OK(s.state == VPStopped && !s.demo);
    [s startLive]; [s second:CACurrentMediaTime() + 21]; OK(s.state == VPStopped && [s.message containsString:@"20秒"]); gHold = NO;
    NSUInteger st = 0, sp = 0; for (NSString *l in gLog) { st += [l isEqual:@"start"]; sp += [l isEqual:@"stop"]; }
    OK(st == sp && st == 7, "start %lu stop %lu", st, sp);
    // 監視: 5秒無着信、時間切れ
    [s startLive]; gFrame(good); double n = CACurrentMediaTime(); [s second:n + 4]; OK(s.state == VPLive);
    [s second:n + 6]; OK(s.state == VPStopped && [s.message containsString:@"5秒"]);
    s.limit = 60; [s startMock]; OK(s.state == VPMock); n = CACurrentMediaTime(); [s second:n + 59]; OK(s.state == VPMock && s.remaining < 2);
    [s second:n + 61]; OK(s.state == VPStopped && [s.message containsString:@"時間切れ"]);
    [s startMock]; shown = 0; [s tick:0.016]; OK(shown == 0); [s.model wheel:-100]; [s tick:0.016]; OK(shown == 1);
    [s second:CACurrentMediaTime() + 1]; OK(s.inFPS > 0 && s.outFPS > 0); [s stop:@"-"];
    CGImageRelease(good); CGImageRelease(wrong);
}
static void controller(NSString *dir) {
    VPController *c = [VPController new]; OK(!c.panel.visible && c.output == nil);
    [c mock:nil]; OK(c.session.state == VPMock && c.output && c.kind == 0 && !c.output.visible && c.surface.layer.contents);
    CGPoint uv = {264, 228}; NSSize z = c.surface.bounds.size; double k = MIN(z.width / VPW, z.height / VPH);
    CGPoint p = {(uv.x + .5) * k + (z.width - VPW * k) / 2, (uv.y + .5) * k + (z.height - VPH * k) / 2};
    [c.surface pointer:0 at:p time:1]; [c.surface pointer:2 at:p time:1.1]; OK(c.session.model.count == 1);
    // パネルをオフスクリーン描画し、部品がはみ出さないことを確認
    NSView *v = c.panel.contentView; [v layoutSubtreeIfNeeded];
    for (NSView *x in v.subviews) OK(NSContainsRect(v.bounds, x.frame), "%s", x.description.UTF8String);
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds]; [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"panel.png"] atomically:YES];
    OK([c openOutput:1] && c.surface.transport); OK(![c openOutput:2] && c.kind == 1); // 画面未選択なら全画面は拒否
    [c.output close]; OK(c.session.state == VPStopped && !c.output && !c.surface);
    [c mock:nil]; [c stop:nil]; OK(!c.output);
    // 全画面の部品は余白の中、マーカーと重ならない
    v = [c transportViewWithSize:NSMakeSize(2560, 1440) overlay:YES]; NSRect mk = NSMakeRect(96, 512, 64, 384), im = NSMakeRect(292, 0, 1976, 1440);
    OK(v.subviews.count == 4 && NSEqualRects(c.surface.frame, NSMakeRect(0, 0, 2560, 1440)));
    for (NSView *x in v.subviews) if (x != c.surface) OK(!NSIntersectsRect(x.frame, mk) && !NSIntersectsRect(x.frame, im) && NSContainsRect(v.bounds, x.frame), "%s", x.description.UTF8String);
    [c closeOutput];
}
static NSUInteger Starts(void) { NSUInteger n = 0; for (NSString *l in gLog) n += [l isEqual:@"start"]; return n; }
static void guards(void) {
    NSDictionary *ok = @{@"kCGSSessionOnConsoleKey": @YES, @"kCGSessionLoginDoneKey": @YES};
    NSDictionary *(^with)(NSString *, id) = ^(NSString *k, id v) { NSMutableDictionary *d = ok.mutableCopy; d[k] = v; return (NSDictionary *)d; };
    OK(!VPEnvProblem(ok, YES, NO)); OK(!VPEnvProblem(with(@"CGSSessionScreenIsLocked", @NO), YES, NO));
    OK([VPEnvProblem(with(@"CGSSessionScreenIsLocked", @YES), YES, NO) containsString:@"ロック"]);
    OK([VPEnvProblem(with(@"CGSSessionScreenIsLocked", @"?"), YES, NO) containsString:@"ロック"]); // 読めない値は不可
    OK(VPEnvProblem(nil, YES, NO)); OK(VPEnvProblem(@{}, YES, NO));
    OK(VPEnvProblem(with(@"kCGSSessionOnConsoleKey", @NO), YES, NO)); OK(VPEnvProblem(with(@"kCGSessionLoginDoneKey", nil), YES, NO));
    OK([VPEnvProblem(ok, NO, NO) containsString:@"主画面"]); OK([VPEnvProblem(ok, YES, YES) containsString:@"主画面"]);
    printf("  このMacの現在の判定（読み取りのみ）: %s / 残留 %lu\n", (VPEnvBlocker() ?: @"作成可").UTF8String, VPLabDisplays().count);

    [gLog removeAllObjects]; gScreen = Fake(720, 988, 2); CGImageRef good = Img(VPW, VPH);
    VPSession *s = [VPSession new]; s.residueDelay = 0.05;
    gEnvMsg = @"画面がロックされています。"; [s startLive]; OK(s.state == VPStopped && gLog.count == 0 && [s.message containsString:@"ロック"]);
    [s startMock]; [s second:CACurrentMediaTime() + 1]; OK(s.state == VPMock); [s stop:@"-"]; OK(!s.cleaning && gLog.count == 0); // 見本は画面に触れない
    gEnvMsg = nil; gLeft = @[@77]; [s startLive]; OK(s.state == VPStopped && gLog.count == 0 && [s.message containsString:@"77"]); gLeft = nil;
    gHold = YES; [s startLive]; OK(s.state == VPStarting); gEnvMsg = @"画面がロックされています。"; gLate(gScreen, nil); // 作成中のロック
    OK(s.state == VPStopped && !s.demo && [gLog isEqual:(@[@"start", @"stop"])], "%s", gLog.description.UTF8String); gHold = NO; gEnvMsg = nil;
    [s startLive]; gFrame(good); OK(s.state == VPLive); [s second:CACurrentMediaTime() + 1]; OK(s.state == VPLive);
    gEnvMsg = @"画面がロックされています。"; [s second:CACurrentMediaTime() + 2]; OK(s.state == VPStopped && [s.message containsString:@"ロック"] && [gLog.lastObject isEqual:@"stop"]); gEnvMsg = nil;
    // 停止後の残留を報告し、消えたら取り下げる
    OK(s.cleaning && !s.residue); gLeft = @[@4242]; Wait(2, ^{ return (BOOL)!s.cleaning; });
    OK(!s.cleaning && [s.residue containsString:@"4242"] && [s.residue containsString:@"ログアウト"]);
    gLeft = nil; [s checkResidue]; OK(!s.residue);
    [s startLive]; [s stop:@"-"]; Wait(2, ^{ return (BOOL)!s.cleaning; }); OK(!s.cleaning && !s.residue);
    // 実際のタイマーによる時間切れ
    s.limit = 1.2; [s startMock]; [s startTimer]; double t = CACurrentMediaTime(); Wait(5, ^{ return (BOOL)(s.state == VPStopped); });
    OK(s.state == VPStopped && [s.message containsString:@"時間切れ"] && CACurrentMediaTime() - t < 3.5);
    [s startLive]; gFrame(good); [s startTimer]; Wait(5, ^{ return (BOOL)(s.state == VPStopped); });
    OK(s.state == VPStopped && [s.message containsString:@"時間切れ"] && [gLog.lastObject isEqual:@"stop"] && !s.demo);
    CGImageRelease(good);
}
// 窓を表示せずにビューを 1440x1976px へ描く
static CGImageRef Shot(NSView *v) CF_RETURNS_RETAINED {
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:VPW pixelsHigh:VPH bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    r = [r bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace]; r.size = v.bounds.size;
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    return CGImageRetain(r.CGImage);
}
static void fallback(NSString *dir) {
    CGImageRef good = Img(VPW, VPH); VPSession *s = [VPSession new]; __block int shown = 0; s.onImage = ^(CGImageRef i) { shown++; };
    for (int one = 0; one < 2; one++) {
        gOneX = one; gScreen = one ? Fake(1440, 1976, 1) : Fake(720, 988, 2);
        [s startLive]; NSView *v = s.demo.contentView; NSSize px = one ? NSMakeSize(1440, 1976) : NSMakeSize(720, 988);
        OK(s.state == VPStarting && s.oneX == one && s.demo && !s.demo.visible, "%s", s.message.UTF8String); if (!s.demo) continue;
        OK(NSEqualSizes(s.demo.frame.size, px) && NSEqualSizes(v.frame.size, px) && NSEqualSizes(v.bounds.size, NSMakeSize(720, 988)), "%s %s", NSStringFromRect(v.frame).UTF8String, NSStringFromRect(v.bounds).UTF8String);
        OK([s.model.mode containsString:one ? @"1倍" : @"2倍"] && [s.scaleText containsString:one ? @"HiDPIではありません" : @"2倍 HiDPI"]);
        CGImageRef a = Shot(v), b = [s.model newImage]; uint32_t *p = Bytes(a), *q = Bytes(b); size_t pat = 0, all = 0;
        for (int y = 0; y < VPH; y++) for (int x = 0; x < VPW; x++) {
            BOOL d = ((p[y * VPW + x] ^ q[y * VPW + x]) & 0xFFFFFF) != 0; all += d;
            pat += d && ((y >= 304 && y < 432) || x == 0 || y == 0 || x == VPW - 1 || y == VPH - 1);
        }
        OK(pat == 0, "1px模様と外周の不一致 %zu", pat); OK(all < (size_t)VPW * VPH / 100, "全体 %zu", all);
        printf("  %d倍: 窓の描画と基準画像の差 %zu / %d 画素\n", one ? 1 : 2, all, VPW * VPH);
        PNG(a, dir, one ? @"demo-1x.png" : @"demo-2x.png"); free(p); free(q); CGImageRelease(a); CGImageRelease(b);
        gFrame(good); OK(s.state == VPLive && [s.message containsString:one ? @"1倍" : @"2倍"]); [s stop:@"-"]; OK(!s.oneX && !s.scaleText);
    }
    OK(shown == 2);
    gNoCat = YES; [s startLive]; OK(s.state == VPStopped && [s.message containsString:@"想定と違"]); // 代替表示の無いEngineでは1倍を認めない
    gOneX = NO; gScreen = Fake(720, 988, 2); [s startLive]; OK(s.state == VPStarting && !s.oneX && s.demo); [s stop:@"-"]; gNoCat = NO;
    gScreen = Fake(1440, 1976, 1); [s startLive]; OK(s.state == VPStopped); // Engineの申告と実寸が食い違えば中止
    gScreen = Fake(720, 988, 2); CGImageRelease(good);
}
static void Panel(VPController *c, NSString *dir, NSString *name) {
    NSView *v = c.panel.contentView; [v layoutSubtreeIfNeeded];
    for (NSView *x in v.subviews) OK(NSContainsRect(v.bounds, x.frame), "%s %s", name.UTF8String, x.description.UTF8String);
    OK(v.fittingSize.height <= v.bounds.size.height + 1 && v.bounds.size.height < 800, "%s %.0f/%.0f", name.UTF8String, v.fittingSize.height, v.bounds.size.height);
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds]; [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
}
static NSEvent *Key(unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"x" charactersIgnoringModifiers:@"x" isARepeat:NO keyCode:code];
}
static void safety(NSString *dir) {
    [gLog removeAllObjects]; gScreen = Fake(720, 988, 2); __block int asked = 0, quits = 0;
    VPController *c = [VPController new]; c.onQuit = ^{ quits++; }; c.session.residueDelay = 0.05;
    OK(gLog.count == 0 && c.session.state == VPStopped); // 起動だけでは何も作らない
    OK([c.mockButton.title isEqual:@"見本で試す"] && [c.mockButton.keyEquivalent isEqual:@"\r"] && c.mockButton.enabled && c.liveButton.keyEquivalent.length == 0);
    Panel(c, dir, @"panel-start.png");
    [c live:nil]; OK(gLog.count == 0 && c.session.state == VPStopped); // テスト時の既定の確認は必ず「いいえ」
    c.confirm = ^BOOL { asked++; return NO; }; [c live:nil]; OK(asked == 1 && gLog.count == 0);
    gEnvMsg = @"画面がロックされています。"; [c live:nil]; OK(asked == 1 && gLog.count == 0 && [c.session.message containsString:@"ロック"]); gEnvMsg = nil;
    c.confirm = ^BOOL { asked++; gEnvMsg = @"画面がロックされています。"; return YES; }; [c live:nil]; OK(asked == 2 && gLog.count == 0); gEnvMsg = nil; // 確認中のロック
    NSAlert *a = [c experimentAlert]; NSString *all = [a.messageText stringByAppendingString:a.informativeText];
    OK(a.buttons.count == 2 && [a.buttons[0].title isEqual:@"キャンセル"] && [a.buttons[0].keyEquivalent isEqual:@"\r"] && a.buttons[1].keyEquivalent.length == 0);
    OK([all containsString:@"14.5"] && [all containsString:@"残った"] && [all containsString:@"ログアウト"] && !a.window.visible);
    // Esc
    [c mock:nil]; OK(gLog.count == 0 && c.session.state == VPMock); NSEvent *k = Key(0); OK([c handleKey:k] == k && c.session.state == VPMock);
    OK([c handleKey:Key(53)] == nil && c.session.state == VPStopped && !c.output); k = Key(53); OK([c handleKey:k] == k);
    c.confirm = ^BOOL { return YES; }; [c live:nil]; OK(c.session.state == VPStarting && Starts() == 1 && c.output);
    OK([c handleKey:Key(53)] == nil && c.session.state == VPStopped && [gLog.lastObject isEqual:@"stop"] && !c.liveButton.enabled && c.mockButton.enabled);
    Wait(2, ^{ return (BOOL)!c.session.cleaning; }); OK(c.liveButton.enabled);
    [c live:nil]; [c suspended:nil]; OK(c.session.state == VPStopped && [c.session.message containsString:@"ロック"] && [gLog.lastObject isEqual:@"stop"]);
    // 残留の表示と終了
    gLeft = @[@4242]; Wait(2, ^{ return (BOOL)!c.session.cleaning; }); OK(c.session.residue && !c.liveButton.enabled && c.mockButton.enabled); Panel(c, dir, @"panel-residue.png");
    gLeft = nil; [c.session checkResidue]; OK(c.liveButton.enabled);
    [c live:nil]; [c quit:nil]; OK(c.session.state == VPStopped && quits == 0); Wait(2, ^{ return (BOOL)(quits > 0); }); OK(quits == 1);
    [c live:nil]; gLeft = @[@4242]; [c quit:nil]; Wait(2, ^{ return (BOOL)!c.session.cleaning; }); OK(quits == 1 && c.session.residue); // 残っていれば知らせて待つ
    [c quit:nil]; OK(quits == 2); gLeft = nil; [c.session checkResidue]; OK(quits == 2);
    [c mock:nil]; OK(![c windowShouldClose:c.panel] && quits == 3 && c.session.state == VPStopped);
    // 作成できない環境でも見本は動く
    gErr = Err(@"このmacOSでは仮想画面を利用できません。"); [c live:nil]; OK(c.session.state == VPStopped && !c.output && [c.session.message containsString:@"見本は使えます"]); gErr = nil;
    Panel(c, dir, @"panel-error.png"); [c mock:nil]; OK(c.session.state == VPMock); Panel(c, dir, @"panel-mock.png"); [c stop:nil];
    NSRect vis = NSMakeRect(0, 0, 1440, 875), pn = NSMakeRect(40, 100, 444, 640), r = VPPlace(vis, pn, NSMakeSize(500, 686));
    OK(!NSIntersectsRect(r, pn) && NSContainsRect(vis, r)); r = VPPlace(vis, NSMakeRect(900, 100, 444, 640), NSMakeSize(500, 686)); OK(NSMaxX(r) <= 900 && NSContainsRect(vis, r));
    OK(NSContainsRect(vis, VPPlace(vis, pn, NSMakeSize(1152, 648)))); OK(NSMidX(VPPlace(vis, NSMakeRect(5000, 0, 10, 10), NSMakeSize(500, 600))) == 720);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        gHeadless = YES; gEnv = TEnv; gSupport = TSupport; gLab = TLab; gLog = [NSMutableArray new]; NSApplication.sharedApplication.activationPolicy = NSApplicationActivationPolicyProhibited;
        NSString *dir = argc > 1 ? @(argv[1]) : NSTemporaryDirectory();
        puts("座標"); geometry(); puts("画素"); raster(); puts("デモ"); demo(dir); puts("セッション"); session(); puts("操作パネル"); controller(dir);
        puts("安全判定"); guards(); puts("1倍の代替表示"); fallback(dir); puts("起動・警告・終了"); safety(dir);
        for (NSWindow *w in NSApp.windows) OK(!w.visible, "%s", w.description.UTF8String); // 窓を一度も表示していない
        printf("%s: 成功 %d / 失敗 %d\n", gFail ? "NG" : "OK", gPass, gFail);
    }
    return gFail ? 1 : 0;
}
