#define MK_TESTING 1
#import "main.m"
#import <objc/runtime.h>
static int gFail, gPass;
#define OK(c) do { if (c) gPass++; else { gFail++; fprintf(stderr, "NG %d: %s\n", __LINE__, #c); } } while (0)

// ---- 代役: 呼び出し順を gLog へ残す。実際の窓・画面・許可・ホットキーには触れない
static NSMutableArray<NSString *> *gLog; static NSArray *gChoices; static NSDictionary *gBegan; static NSScreen *gBeganOn;
static void (^gFrame)(CGImageRef, NSString *); static void (^gHubError)(NSString *); static BOOL gInputOK = YES, gLinkOK = YES, gHubThrows;
static void (^gKeys)(NSString *, int, int); static int gLinkRole = -1;
static NSUInteger gDowns, gPackets; static BOOL gHasScroll; static id gScroll; // gHasScroll=NO の間は scrollStatus の無い Hub
static BOOL gHasFlow, gFlow; // gHasFlow=NO の間は flowAvailable の無い古い Link
static BOOL gHasHaas, gReplyInside, gReplyReady; static void (^gReply)(int); static int gReplySets; // gHasHaas=NO の間は haasReply の無い古い Hub。gReplyInside=YES なら input の途中で結果を返す行儀の悪い Hub
static BOOL gHasWhy; static int gWhy, gWhyReads; // gHasWhy=NO の間は lastHaasRefusal の無い Hub。gWhyReads は読まれた回数
static NSScreen *gVScreen; static NSError *gVErr; static BOOL gOneX, gHold; static void (^gLate)(NSScreen *, NSError *);
@implementation MKHub
- (NSArray *)choices { return gChoices; }
- (void)begin:(NSDictionary *)c screen:(NSScreen *)s frame:(void (^)(CGImageRef, NSString *))f error:(void (^)(NSString *))e { [gLog addObject:@"hub+"]; gReplyReady = gReply != nil; gBegan = c; gBeganOn = s; gFrame = f; gHubError = e; }
- (BOOL)input:(NSString *)a x:(int)x y:(int)y { [gLog addObject:[NSString stringWithFormat:@"%@ %d,%d", a, x, y]]; if (gReplyInside) gReply(1); return gInputOK; }
- (void)stop { [gLog addObject:@"hub-"]; if (gHubThrows) [NSException raise:@"t" format:@"t"]; }
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(scrollStatus) ? gHasScroll : s == @selector(setHaasReply:) || s == @selector(haasReply) ? gHasHaas : s == @selector(lastHaasRefusal) ? gHasWhy : [super respondsToSelector:s]; }
// Hub.h に haasReply が宣言される前でも後でも同じ代役が使えるよう、両方の読み書きを自分で持つ
- (void)setHaasReply:(void (^)(int))b { if (!gHasHaas) [NSException raise:@"t" format:@"確かめずに呼んだ"]; gReply = [b copy]; gReplySets++; }
- (void (^)(int))haasReply { return gReply; }
- (int)lastHaasRefusal { if (!gHasWhy) [NSException raise:@"t" format:@"確かめずに呼んだ"]; gWhyReads++; [gLog addObject:@"why"]; return gWhy; }
- (NSString *)scrollStatus { if (!gHasScroll) [NSException raise:@"t" format:@"確かめずに呼んだ"]; return gScroll; }
@end
@implementation MKLink
- (BOOL)start:(void (^)(NSString *, int, int))h { [gLog addObject:@"link+"]; gKeys = h; return gLinkOK; }
- (void)setRole:(int)r { gLinkRole = r; }
- (void)stop { [gLog addObject:@"link-"]; }
- (NSUInteger)downCount { return gDowns; }
- (NSUInteger)packetCount { return gPackets; }
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(flowAvailable) ? gHasFlow : [super respondsToSelector:s]; }
- (BOOL)flowAvailable { if (!gHasFlow) [NSException raise:@"t" format:@"確かめずに呼んだ"]; return gFlow; }
@end
@implementation VPDisplay { BOOL _allow; }
- (BOOL)allowsOneXFallback { return _allow; }
- (void)setAllowsOneXFallback:(BOOL)a { _allow = a; }
- (BOOL)usingOneXFallback { return gOneX && _allow; }
- (NSString *)scaleLabel { return gOneX ? @"代替表示：1440×1976（1倍、HiDPIではありません）" : @"720×988（2倍 HiDPI、1440×1976画素）"; }
- (void)prepareContentView:(NSView *)v {}
- (void)start:(void (^)(NSScreen *, NSError *))d { [gLog addObject:@"vd+"]; if (gHold) gLate = d; else d(gVScreen, gVErr); }
- (void)beginCaptureOfWindow:(NSWindow *)w frame:(void (^)(CGImageRef))f error:(void (^)(NSError *))e { [gLog addObject:@"vdcap"]; }
- (void)stop { [gLog addObject:@"vd-"]; }
@end
@interface FakeScreen : NSScreen
@property (nonatomic) NSRect f; @property (nonatomic) CGFloat s; @property (nonatomic) unsigned n; @property (nonatomic) BOOL lab; @property (nonatomic, copy) NSString *t; @property (nonatomic) double bar, dock;
@end
@implementation FakeScreen
- (NSRect)frame { return self.f; }
- (NSRect)visibleFrame { NSRect r = self.f; r.origin.y += self.dock; r.size.height -= self.dock + self.bar; return r; }
- (CGFloat)backingScaleFactor { return self.s; }
- (NSString *)localizedName { return self.t; }
- (NSDictionary *)deviceDescription { return @{@"NSScreenNumber": @(self.n)}; }
@end
static FakeScreen *Fake(unsigned n, NSString *t, double x, double w, double h, double s) { FakeScreen *f = [FakeScreen new]; f.n = n; f.t = t; f.f = NSMakeRect(x, 0, w, h); f.s = s; return f; }
static NSArray *gFakes, *gLeft; static NSString *gEnvMsg; static BOOL gHaveSC = YES, gHaveAX = YES; static int gAskedSC, gAskedAX;
static NSArray<NSScreen *> *TScreens(void) { return gFakes; }
static MKFacts TFacts(NSScreen *s) { FakeScreen *f = (FakeScreen *)s; return (MKFacts){(size_t)(f.f.size.width * f.s), (size_t)(f.f.size.height * f.s), 0, f.lab}; }
static NSString *TEnv(void) { return gEnvMsg; }
static NSString *TSupport(void) { return nil; }
static NSArray<NSNumber *> *TLab(void) { return gLeft ?: @[]; }
static BOOL TSC(void) { return gHaveSC; }
static BOOL TAX(void) { return gHaveAX; }
static void TAskSC(void) { gAskedSC++; }
static void TAskAX(void) { gAskedAX++; }
static int TInput(void) { return 0; } // 実際の Haas は調べない。使用状況の確認は input.m
static int gRaised; static NSWindow *gRaisedWin; static NSRect gRaisedAt; static NSString *gRaisedLog; static BOOL gRaisedClean; static MKController *gWatch; // パネルを出す代役。実際には出さない
static void TRaise(NSWindow *w, NSScreen *s) { gRaised++; gRaisedWin = w; gRaisedAt = w.frame; gRaisedAt.origin = MKPanelOrigin(w.frame, s.visibleFrame); gRaisedLog = [gLog componentsJoinedByString:@" "]; gRaisedClean = gWatch && gWatch.session.state == MKIdle && !gWatch.output && !gWatch.session.controlOn; }
static NSDictionary *Ch(int role, int pid, int wid, NSString *t) { return @{@"role": @(role), @"pid": @(pid), @"wid": @(wid), @"title": t}; }

static void Wait(double s, BOOL (^done)(void)) {
    NSDate *t = [NSDate dateWithTimeIntervalSinceNow:s];
    while (!done() && t.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static void Spin(double s) { Wait(s, ^BOOL { return NO; }); }
static CGImageRef Img(int w, int h) CF_RETURNS_RETAINED { // 四隅の色と升目、文字を持つ合成画像
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, VPSRGB(), kBGRA); uint32_t *p = CGBitmapContextGetData(c); size_t rb = CGBitmapContextGetBytesPerRow(c) / 4;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) p[y * rb + x] = ((x / 90 + y / 90) & 1) ? 0xFFF4F1EA : 0xFFDDE6EE;
    [NSGraphicsContext saveGraphicsState]; CGContextSaveGState(c); CGContextTranslateCTM(c, 0, h); CGContextScaleCTM(c, 1, -1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
    [@"合成テスト画像 1440×1976" drawAtPoint:NSMakePoint(90, 180) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:72], NSForegroundColorAttributeName: NSColor.blackColor}];
    CGContextRestoreGState(c); [NSGraphicsContext restoreGraphicsState];
    p[0] = 0xFFFF0000; p[w - 1] = 0xFF00FF00; p[(size_t)(h - 1) * rb] = 0xFF0000FF; p[(size_t)(h - 1) * rb + w - 1] = 0xFFFFFF00;
    CGImageRef i = CGBitmapContextCreateImage(c); CGContextRelease(c); return i;
}
static uint32_t Px(CGImageRef i, int x, int y) {
    CFDataRef d = CGDataProviderCopyData(CGImageGetDataProvider(i)); uint32_t v; memcpy(&v, CFDataGetBytePtr(d) + (size_t)y * CGImageGetBytesPerRow(i) + (size_t)x * 4, 4); CFRelease(d); return v | 0xFF000000;
}
static void PNG(CGImageRef i, NSString *dir, NSString *n) { OK([[[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:n] atomically:YES]); }
static CGImageRef gGood; // 1440x1976
static void Reset(void) {
    gLog = [NSMutableArray new]; gBegan = nil; gBeganOn = nil; gFrame = nil; gHubError = nil; gKeys = nil; gLinkRole = -1; gInputOK = gLinkOK = YES; gHubThrows = NO;
    gDowns = gPackets = 0; gHasScroll = NO; gScroll = nil; gHasFlow = gFlow = NO; gHasHaas = YES; gReplyInside = NO; gReply = nil; gReplySets = 0; gHasWhy = NO; gWhy = gWhyReads = 0;
    gVErr = nil; gOneX = gHold = NO; gLate = nil; gEnvMsg = nil; gLeft = nil; gHaveSC = gHaveAX = YES;
    gRaised = 0; gRaisedWin = nil; gRaisedLog = nil; gRaisedClean = NO; gWatch = nil;
    gFakes = @[Fake(1, @"内蔵Retina", 0, 1512, 982, 2), Fake(2, @"KVM", 1512, 2560, 1440, 1)];
    gChoices = @[Ch(1, 10, 100, @"Rex"), Ch(2, 20, 200, @"資料 - Chrome"), Ch(2, 20, 201, @"資料 - Chrome"), Ch(3, 30, 300, @"Claude")];
}
static MKController *Ready(void) { // 3つとも選び終えた操作パネル
    Reset(); MKController *c = [MKController new]; c.session.residueDelay = 0.05; c.onQuit = ^{ [gLog addObject:@"quit"]; };
    [c.windows[0] selectItemAtIndex:1]; [c.windows[1] selectItemAtIndex:2]; [c.windows[2] selectItemAtIndex:1]; [c picked:nil];
    return c;
}
static CGImageRef Shown(MKController *c) { return (__bridge CGImageRef)c.surface.layer.contents; }
static void Arm(MKController *c) { // 最初の映像 -> 帯 -> 鼓動の変化
    gFrame(gGood, @"2倍"); Wait(2, ^BOOL { return Shown(c) && Px(Shown(c), 2360, 520) == 0xFFFF00FF; });
    [c.session heartbeat]; Wait(2, ^BOOL { return c.session.armed; });
}
static NSString *Log(void) { return [gLog componentsJoinedByString:@" "]; }
static int Clicks(NSButton *b) { NSUInteger n = gLog.count; [NSApp sendAction:b.action to:b.target from:b]; return (int)(gLog.count - n); }

static void geometry(NSString *dir) {
    const int t[5][4] = {{0, 0, 2267, 0}, {1439, 0, 2267, 1439}, {0, 1975, 292, 0}, {1439, 1975, 292, 1439}, {720, 988, 1279, 720}};
    for (int i = 0; i < 5; i++) {
        CGPoint o = VPToOut(CGPointMake(t[i][0], t[i][1])), b = VPToPortrait(CGPointMake(t[i][2], t[i][3]));
        OK(o.x == t[i][2] && o.y == t[i][3]); OK(b.x == t[i][0] && b.y == t[i][1]);
    }
    const uint32_t L[8] = {0xFF00FFFF, 0xFFFF00FF, 0xFFFFFF00, 0xFF00FF00, 0xFF0000FF, 0xFFFF0000, 0xFFFFFFFF, 0xFF00FFFF}, R[4] = {0, 0xFFFF0000, 0xFF00FF00, 0xFF0000FF};
    size_t n = (size_t)VOW * VOH; uint32_t *d = malloc(n * 4), *z = malloc(n * 4), *s = malloc((size_t)VPW * VPH * 4);
    for (size_t i = 0; i < (size_t)VPW * VPH; i++) s[i] = (uint32_t)(i * 2654435761u);
    VPCompose(s, z, 0, 0, 7, YES, 0); // 帯なしなら対応表示も出さない
    size_t bad = 0; for (int v = 0; v < VPH; v++) for (int u = 0; u < VPW; u++) bad += z[(size_t)u * VOW + 2267 - v] != (s[(size_t)v * VPW + u] | 0xFF000000);
    OK(bad == 0);
    const uint32_t V[3] = {0xFF00FFFF, 0xFFFFFF00, 0xFFFF00FF}; // 0.4.7 の目印
    bad = 0; for (int y = 0; y < VOH; y++) for (int x = 0; x < VOW; x++) { // 余白は目印以外すべて同じ暗色。帯なしの時、右にあるのは版の目印と、まだ黒い Haas の応答だけ
        if (x >= 292 && x < 2268) continue;
        uint32_t e = x >= 96 && x < 160 && y >= 512 && y < 896 ? L[(y - 512) / 48] : x >= 2352 && x < 2416 && y >= 1056 && y < 1200 ? V[(y - 1056) / 48] : x >= 2352 && x < 2416 && y >= 1248 && y < 1344 ? 0xFF101010 : 0xFF0B0D10; bad += z[(size_t)y * VOW + x] != e; }
    OK(bad == 0);
    const uint32_t M[8] = {0xFF000000, 0xFFFF0000, 0xFF00FF00, 0xFFFFFF00, 0xFF0000FF, 0xFFFF00FF, 0xFF00FFFF, 0xFFFFFFFF}; // bit0 Rex=赤, bit1 Chrome=緑, bit2 Claude=青
    const uint32_t H[8] = {0xFF101010, 0xFF00FF00, 0xFFFF0000, 0xFFFFFF00, 0xFFFF00FF, 0xFF00FFFF, 0xFF0000FF, 0xFFFFFFFF}; // Haas: まだ無し / 渡せた 緑 / 未起動 赤 / その他の拒否 黄 / 起動失敗 紫 / 前面でない 水色 / 保護入力など 青 / 処理中 白
    for (int h = 0; h < 16; h++) for (int role = 0; role <= 1; role++) { // Haas の応答だけを変えると、変わるのはその2枚だけ。帯が無くても同じ
        VPCompose(s, d, role, 0, 7, YES, h); uint32_t *o = malloc(n * 4); VPCompose(s, o, role, 0, 7, YES, 0);
        bad = 0; for (int y = 0; y < VOH; y++) for (int x = 0; x < VOW; x++) { BOOL in = x >= 2352 && x < 2416;
            uint32_t e = in && y >= 1248 && y < 1296 ? (h % 2 ? 0xFFFFFFFF : 0xFF101010) : in && y >= 1296 && y < 1344 ? H[h / 2] : o[(size_t)y * VOW + x]; bad += d[(size_t)y * VOW + x] != e; }
        OK(bad == 0); free(o);
    }
    for (int k = 0; k < 3 * 2 * 8 * 2; k++) { // 役割・鼓動・登録・短いスクロールの全組み合わせ。帯は従来のまま、増えるのは 4 枚だけ
        int role = k % 3 + 1, beat = k / 3 % 2, mask = k / 6 % 8, flow = k / 48;
        VPCompose(s, d, role, beat, mask, flow, 0); const uint32_t S[5] = {0xFFFF00FF, 0xFF00FFFF, R[role], beat ? 0xFF101010 : 0xFFFFFFFF, 0xFF00FFFF};
        const uint32_t E[4] = {0xFFFFFF00, M[mask], flow ? 0xFF00FFFF : 0xFFFF00FF, 0xFFFFFF00};
        bad = 0; for (int y = 0; y < VOH; y++) for (int x = 0; x < VOW; x++) { BOOL in = x >= 2352 && x < 2416;
            uint32_t e = in && y >= 512 && y < 752 ? S[(y - 512) / 48] : in && y >= 800 && y < 992 ? E[(y - 800) / 48] : z[(size_t)y * VOW + x]; bad += d[(size_t)y * VOW + x] != e; }
        OK(bad == 0);
    }
    VPCompose(s, d, 4, 0, 7, YES, 0); OK(!memcmp(d, z, n * 4)); VPCompose(s, d, -1, 0, 7, YES, 0); OK(!memcmp(d, z, n * 4));
    free(d); free(z); free(s);
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3); double t0 = CACurrentMediaTime(); CGImageRef o = NULL;
    for (int i = 0; i < 10; i++) { CGImageRelease(o); o = VPComposeImage(gGood, p3, 2, i, 7, YES, 0); }
    printf("合成 %.1f ms/枚\n", (CACurrentMediaTime() - t0) * 100); CGColorSpaceRelease(p3);
    OK(Px(o, 2267, 0) == 0xFFFF0000 && Px(o, 2267, 1439) == 0xFF00FF00 && Px(o, 292, 0) == 0xFF0000FF && Px(o, 292, 1439) == 0xFFFFFF00);
    OK(Px(o, 2360, 640) == 0xFF00FF00); CGImageRelease(o);
    const char *names[4] = {"none", "rex", "web", "claude"};
    for (int r = 0; r <= 3; r++) { CGImageRef i = VPComposeImage(gGood, NULL, r, 0, 5, YES, r * 2 + 1); PNG(i, dir, [NSString stringWithFormat:@"transport-%s.png", names[r]]); CGImageRelease(i); }
}
static void screens(void) {
    Reset(); OK(MKID(MKSoleOutput()) == 2); OK(MKID(MKAutoSource(2)) == 1);
    FakeScreen *lab = Fake(9, @"MiniKVM Portrait Lab", 9000, 2560, 1440, 1); lab.lab = YES;
    gFakes = @[gFakes[0], lab]; OK(!MKQualifies(lab)); OK(!MKSoleOutput());
    gFakes = @[Fake(2, @"A", 0, 2560, 1440, 1), Fake(3, @"B", 3000, 2560, 1440, 1)]; OK(!MKSoleOutput()); // 2台なら選ばせる
    OK(MKID(MKAutoSource(2)) == 3);
    gFakes = @[Fake(2, @"A", 0, 2560, 1440, 1), lab]; OK(MKID(MKAutoSource(2)) == 2); // 仮想画面へは置かない
    OK(!MKQualifies(Fake(4, @"5K", 0, 2560, 1440, 2))); OK(!MKQualifies(Fake(5, @"FHD", 0, 1920, 1080, 1))); OK(!MKQualifies(nil));
    NSDictionary *ok = @{(__bridge NSString *)kCGSessionOnConsoleKey: @YES, (__bridge NSString *)kCGSessionLoginDoneKey: @YES};
    NSMutableDictionary *lock = [ok mutableCopy]; lock[@"CGSSessionScreenIsLocked"] = @YES;
    OK(!VPEnvProblem(ok, YES, NO)); OK(VPEnvProblem(lock, YES, NO)); OK(VPEnvProblem(ok, NO, NO)); OK(VPEnvProblem(ok, YES, YES)); OK(VPEnvProblem(nil, YES, NO)); OK(VPEnvProblem(@{}, YES, NO));
    gFakes = @[Fake(2, @"A", 0, 2560, 1440, 1), Fake(3, @"B", 3000, 2560, 1440, 1)]; MKController *c = [MKController new]; OK(c.outputs.selectedItem.representedObject == nil);
    Reset(); gFakes = [gFakes arrayByAddingObject:lab]; c = [MKController new]; OK([c.outputs.selectedItem.representedObject isEqual:@2]);
    OK([c.outputs indexOfItemWithRepresentedObject:@9] == -1 && [c.sources indexOfItemWithRepresentedObject:@9] == -1); OK(![c.outputs itemAtIndex:1].enabled);
}
static void choices(void) {
    Reset(); MKController *c = [MKController new];
    OK([c.windows[0].selectedItem.representedObject[@"wid"] isEqual:@100] && [c.windows[2].selectedItem.representedObject[@"wid"] isEqual:@300]); // 候補が1つだけなら選んでおく
    OK(!c.windows[1].selectedItem.representedObject && [c.windows[1].titleOfSelectedItem isEqual:@"選んでください"]); OK(c.goButton.enabled && c.session.state == MKIdle && !gLog.count); // 2つあれば選ばせる。勝手に始めない
    OK([c.registered.stringValue containsString:@"切り替え可）: Rex、Claude\n"] && [c.registered.stringValue hasSuffix:@"切り替え不可）: Chrome"]);
    OK(![[c.windows[1] itemTitleAtIndex:1] isEqual:[c.windows[1] itemTitleAtIndex:2]]); // 同名の窓も区別できる
    c = Ready(); OK(c.goButton.enabled && c.previewButton.enabled); OK([c.windows[1].selectedItem.representedObject[@"wid"] isEqual:@201]);
    gChoices = @[Ch(3, 30, 300, @"改題"), Ch(2, 20, 201, @"別題"), Ch(2, 20, 200, @"資料 - Chrome"), Ch(1, 10, 101, @"Rex")]; [c reloadChoices:nil];
    OK([c.windows[1].selectedItem.representedObject[@"wid"] isEqual:@201]); OK(!c.windows[0].selectedItem.representedObject); OK([c.session.message containsString:@"Rex"]); OK(!c.goButton.enabled);
    c = Ready(); gChoices = @[Ch(1, 11, 100, @"Rex")]; [c go:nil]; OK(c.session.state == MKIdle && !gLog.count && [c.session.message containsString:@"見つかりません"]); // 開始直前に消えた
    c = Ready(); gHaveAX = NO; [c refresh]; OK(!c.goButton.enabled && !c.askAX.hidden && c.askSC.hidden); [c go:nil]; OK(c.session.state == MKIdle && !gLog.count);
    OK(gAskedSC == 0 && gAskedAX == 0); [c askAX:nil]; OK(gAskedAX == 1 && gAskedSC == 0); [c askSC:nil]; OK(gAskedSC == 1);
}
static void defaults(void) { // 自動の選択、明示した「使わない」、消えた窓
    NSString *(^W)(MKController *, int) = ^(MKController *x, int r) { return [[x.windows[r - 1].selectedItem.representedObject valueForKey:@"wid"] description] ?: @"-"; };
    void (^skip)(MKController *, int) = ^(MKController *x, int r) { NSPopUpButton *p = x.windows[r - 1]; OK([p.lastItem.title isEqual:@"使わない"] && p.lastItem.enabled); [p selectItem:p.lastItem]; [x picked:p]; };
    NSArray *all; Reset(); all = gChoices; gChoices = @[]; MKController *c = [MKController new];
    for (int r = 1; r <= 3; r++) OK([W(c, r) isEqual:@"-"] && [c.windows[r - 1].titleOfSelectedItem isEqual:@"ウィンドウがありません"]);
    OK([c.registered.stringValue containsString:@"可）: なし\n"] && [c.registered.stringValue hasSuffix:@"不可）: Rex、Chrome、Claude"] && !c.goButton.enabled && [c.session.message length] == 0);
    gChoices = all; [c applicationDidBecomeActive:[NSNotification notificationWithName:@"x" object:nil]]; OK([W(c, 1) isEqual:@"100"] && [W(c, 2) isEqual:@"-"] && [W(c, 3) isEqual:@"300"]); // 後から現れた1つも選ぶ
    gChoices = @[all[0], all[1], all[3]]; [c reloadChoices:nil]; OK([W(c, 2) isEqual:@"200"]); // あいまいさが消えて1つになった
    gChoices = all; [c reloadChoices:nil]; OK([W(c, 2) isEqual:@"200"]); // 増えても選択は変わらない
    // 消えた窓の代わりは、何度更新しても、候補が1つでも選ばない
    gChoices = @[Ch(1, 10, 101, @"Rex"), all[2], all[3]];
    for (int i = 0; i < 3; i++) { [c reloadChoices:nil]; OK([W(c, 1) isEqual:@"-"] && [W(c, 2) isEqual:@"-"] && [W(c, 3) isEqual:@"300"]); OK([c.windows[0].titleOfSelectedItem isEqual:@"選び直してください"]); }
    OK([c.session.message containsString:@"Rex、Chrome"] && !c.goButton.enabled && [c.registered.stringValue hasSuffix:@"不可）: Rex、Chrome"]);
    gChoices = @[]; [c reloadChoices:nil]; gChoices = @[Ch(1, 10, 102, @"Rex")]; [c reloadChoices:nil]; OK([W(c, 1) isEqual:@"-"] && [W(c, 3) isEqual:@"-"]); // いったん空になっても忘れない
    [c.windows[0] selectItemAtIndex:1]; [c picked:nil]; [c reloadChoices:nil]; OK([W(c, 1) isEqual:@"102"] && c.goButton.enabled); // 選び直せば元どおり
    // 使わない: 更新しても、候補が無くなって戻っても保つ。選び直せば使える
    c = Ready(); skip(c, 3); OK([W(c, 3) isEqual:@"-"] && [c.registered.stringValue hasSuffix:@"不可）: Claude"]);
    for (NSArray *a in @[gChoices, @[], gChoices]) { gChoices = a; [c reloadChoices:nil]; OK([W(c, 3) isEqual:@"-"] && [c.windows[2].titleOfSelectedItem isEqual:@"使わない"]); }
    OK(![c.session.message containsString:@"Claude"]); // 外した役割を「見つからない」とは言わない
    [c.windows[2] selectItemAtIndex:1]; [c picked:nil]; [c reloadChoices:nil]; OK([W(c, 3) isEqual:@"300"]);
    c = Ready(); skip(c, 1); OK(!c.goButton.enabled); [c go:nil]; OK(c.session.state == MKIdle && !gLog.count);
    c = Ready(); skip(c, 2); [c go:nil]; Arm(c); OK(!c.session.request.choices[@2] && Px(Shown(c), 2360, 860) == 0xFFFF00FF && ![c.roles isEnabledForSegment:1]); OK([c.registered.stringValue hasSuffix:@"不可）: Chrome"]);
    [gLog removeAllObjects]; gKeys(@"web", 0, 0); Spin(0.03); OK(!gLog.count && c.session.role == 1 && c.session.state == MKLive); [c stop:nil]; // 未登録へは切り替わらない
    c = Ready(); [c go:nil]; gChoices = @[]; [c reloadChoices:nil]; OK([W(c, 1) isEqual:@"100"]); [c stop:nil]; // 動作中は選択を変えない
}
static void flow(void) {
    MKController *c = Ready(); [c go:nil]; OK(Px(Shown(c), 2360, 810) == 0xFF0B0D10);
    gKeys(@"flow0", 45, 61); OK([Log() isEqual:@"link+ hub+"]); Arm(c); // 受け付ける前は渡さない
    uint32_t (^E)(int) = ^(int i) { return Px(Shown(c), 2415, 800 + i * 48 + 47); };
    OK(E(0) == 0xFFFFFF00 && E(1) == 0xFFFFFFFF && E(2) == 0xFFFF00FF && E(3) == 0xFFFFFF00); // 古い Link は赤紫
    gHasFlow = YES; [c.session heartbeat]; Spin(0.1); OK(E(2) == 0xFFFF00FF); gFlow = YES; [c.session heartbeat]; Wait(2, ^BOOL { return E(2) == 0xFF00FFFF; }); OK(E(2) == 0xFF00FFFF && E(1) == 0xFFFFFFFF);
    [gLog removeAllObjects]; NSMutableArray *want = [NSMutableArray new];
    for (int i = 0; i < 16; i++) { NSString *a = [NSString stringWithFormat:@"flow%d", i]; int x = i * 90 + 45, y = (int)((i + 0.5) * 123.5); gKeys(a, x, y); [want addObject:[NSString stringWithFormat:@"%@ %d,%d", a, x, y]]; }
    for (int i = 0; i < 16; i++) { NSString *a = [NSString stringWithFormat:@"hflow%d", i]; int x = i * 90 + 45, y = (int)((i + 0.5) * 123.5); gKeys(a, x, y); [want addObject:[NSString stringWithFormat:@"%@ %d,%d", a, x, y]]; } // 横のスクロール
    OK([gLog isEqual:want]); [gLog removeAllObjects];
    for (NSString *a in @[@"flow", @"flow16", @"flow-1", @"flow00", @"flow01", @"flow015", @"flow1 ", @" flow1", @"flow1\n", @"flow1.0", @"flow+1", @"Flow1", @"FLOW1", @"flowA", @"flow１", @"flow1flow1", @"up0", @"tap1", @"", @"hflow", @"hflow16", @"hflow01", @"Hflow1", @"hFlow1", @"hflow1 ", @"xflow1", @"vflow1"]) gKeys(a, 45, 61);
    gKeys(@"flow3", 1440, 0); gKeys(@"flow3", 0, 1976); gKeys(@"flow3", -1, 0); gKeys(@"flow3", 0, -1); gKeys(@"hflow3", 1440, 0); gKeys(@"hflow3", 0, -1); OK(!gLog.count);
    for (NSString *a in @[@"tap", @"right", @"up", @"down", @"fastUp", @"fastDown"]) { gKeys(a, 1, 2); OK([gLog.lastObject isEqual:[a stringByAppendingString:@" 1,2"]]); } // 従来の操作も残る
    gInputOK = NO; gKeys(@"flow3", 45, 61); OK([c.session.message containsString:@"操作できない"]); gInputOK = YES;
    c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; Wait(2, ^BOOL { return E(0) == 0xFF0B0D10; }); for (int i = 0; i < 4; i++) OK(E(i) == 0xFF0B0D10); // 操作を止めれば対応表示も消える
    [c stop:nil];
}
static void live(NSString *dir) {
    MKController *c = Ready(); [c go:nil];
    OK([Log() isEqual:@"link+ hub+"]); OK(MKID(gBeganOn) == 1 && [gBegan[@"wid"] isEqual:@100]); OK(gLinkRole == 0);
    NSPanel *o = (NSPanel *)c.output; OK([o isKindOfClass:NSPanel.class] && (o.styleMask & NSWindowStyleMaskNonactivatingPanel) && !o.canBecomeKeyWindow && !o.canBecomeMainWindow && o.opaque && !o.hidesOnDeactivate && o.level > NSFloatingWindowLevel);
    OK(!o.visible); OK(NSEqualRects(o.frame, NSMakeRect(1512, 0, 2560, 1440))); OK(c.exitButton && NSMaxX(c.exitButton.frame) <= 292 && NSMaxY(c.exitButton.frame) <= 512 && NSMaxY(c.leftLabel.frame) <= 512 && [c.exitButton acceptsFirstMouse:nil]);
    OK(Px(Shown(c), 2360, 520) == 0xFF0B0D10 && Px(Shown(c), 100, 520) == 0xFF00FFFF);
    gKeys(@"tap", 5, 5); OK([Log() isEqual:@"link+ hub+"]);
    gFrame(gGood, @"2倍"); OK(c.session.state == MKLive); Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFFFF00FF; });
    OK(Px(Shown(c), 2360, 620) == 0xFFFF0000 && Px(Shown(c), 2360, 670) == 0xFFFFFFFF); Spin(0.05);
    OK(!c.session.armed && gLinkRole == 0); gKeys(@"tap", 5, 5); OK(gLog.count == 2); // 鼓動が変わるまでは受け付けない
    [c.session heartbeat]; Wait(2, ^BOOL { return c.session.armed; }); OK(gLinkRole == 1 && Px(Shown(c), 2360, 670) == 0xFF101010);
    PNG(Shown(c), dir, @"transport-live.png");
    gKeys(@"tap", 1439, 1975); OK([gLog.lastObject isEqual:@"tap 1439,1975"]); gKeys(@"fastDown", 0, 0); OK([gLog.lastObject isEqual:@"fastDown 0,0"]);
    NSUInteger n = gLog.count; gKeys(@"tap", 1440, 0); gKeys(@"tap", 0, 1976); gKeys(@"tap", -1, 0); gKeys(@"drag", 1, 1); OK(gLog.count == n);
    gInputOK = NO; gKeys(@"tap", 1, 1); OK([c.session.message containsString:@"操作できない"]); gInputOK = YES; gKeys(@"tap", 1, 1); OK(![c.session.message containsString:@"操作できない"]);
    // 切替: 旧Hub停止が先。遅れて届く古い映像と古いエラーは無視
    void (^oldF)(CGImageRef, NSString *) = gFrame; void (^oldE)(NSString *) = gHubError; [gLog removeAllObjects];
    gKeys(@"web", 0, 0); Wait(1, ^BOOL { return gLog.count >= 2; }); OK([Log() isEqual:@"hub- hub+"]); OK([gBegan[@"wid"] isEqual:@201]); OK(gLinkRole == 0 && !c.session.armed && c.session.state == MKPreparing);
    oldF(gGood, @""); oldE(@"古い"); OK(c.session.state == MKPreparing); Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); OK(Px(Shown(c), 2360, 520) == 0xFF0B0D10 && Px(Shown(c), 1000, 700) == 0xFF1A1D22);
    gKeys(@"tap", 1, 1); gKeys(@"claude", 0, 0); Spin(0.05); OK([Log() isEqual:@"hub- hub+"]);
    Arm(c); OK(gLinkRole == 2 && Px(Shown(c), 2360, 620) == 0xFF00FF00);
    gKeys(@"web", 0, 0); Spin(0.03); OK([Log() isEqual:@"hub- hub+"]); // 同じ役割は何もしない
    gChoices = @[Ch(2, 20, 201, @"x")]; gKeys(@"claude", 0, 0); Spin(0.03); OK([Log() isEqual:@"hub- hub+"] && c.session.state == MKLive && c.session.role == 2); // 消えた窓へは切り替えない
    // 操作の一時停止で帯が消え、再開すると鼓動から確かめ直す
    c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; });
    OK([gLog.lastObject isEqual:@"link-"] && !c.session.armed && Px(Shown(c), 2360, 520) == 0xFF0B0D10); n = gLog.count; gKeys(@"tap", 1, 1); gKeys(@"stop", 0, 0); Spin(0.03); OK(gLog.count == n && c.session.state == MKLive);
    c.controlBox.state = NSControlStateValueOn; [c toggleControl:nil]; Arm(c); OK(gLinkRole == 2);
    // iPadからの停止
    [gLog removeAllObjects]; void (^k)(NSString *, int, int) = gKeys; k(@"stop", 0, 0); OK(c.session.state == MKLive); Wait(1, ^BOOL { return c.session.state == MKIdle; });
    OK([Log() isEqual:@"link- hub-"] && !c.output && gLinkRole == 0); k(@"tap", 1, 1); gFrame(gGood, @""); gHubError(@"遅い"); Spin(0.03); OK([Log() isEqual:@"link- hub-"] && c.session.state == MKIdle);
    OK(c.goButton.enabled); [c go:nil]; OK(c.session.state == MKPreparing); [gLog removeAllObjects]; OK(Clicks(c.exitButton) == 2 && c.session.state == MKIdle); // 左余白の停止と再開始
}
static void failures(void) {
    MKController *c; NSArray<void (^)(MKController *)> *stops = @[
        ^(MKController *x) { gHubError(@"窓が閉じました。"); }, ^(MKController *x) { CGImageRef i = Img(720, 988); gFrame(i, @""); CGImageRelease(i); },
        ^(MKController *x) { [x.session second:CACurrentMediaTime() + 14401]; OK([x.session.message isEqual:@"4時間たったため自動停止しました。"]); }, ^(MKController *x) { gEnvMsg = @"画面がロックされています。"; [x.session second:CACurrentMediaTime()]; },
        ^(MKController *x) { gFakes = @[gFakes[0]]; [x screensChanged:nil]; }, ^(MKController *x) { gFakes = @[gFakes[1]]; [x screensChanged:nil]; },
        ^(MKController *x) { gFakes = @[gFakes[0], Fake(2, @"KVM", 1512, 1920, 1080, 1)]; [x screensChanged:nil]; }, ^(MKController *x) { [x suspended:nil]; },
        ^(MKController *x) { NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\x1b" charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53]; OK(![x handleKey:e]); },
        ^(MKController *x) { gHubThrows = YES; [x stop:nil]; }, ^(MKController *x) { [x applicationWillTerminate:[NSNotification notificationWithName:@"x" object:nil]]; }];
    for (void (^f)(MKController *) in stops) {
        c = Ready(); [c go:nil]; Arm(c); OK(c.session.armed); [gLog removeAllObjects]; f(c);
        BOOL ok = c.session.state == MKIdle && [Log() isEqual:@"link- hub-"] && !c.output && c.session.message.length; if (!ok) fprintf(stderr, "stop case %lu: %s\n", (unsigned long)[stops indexOfObject:f], Log().UTF8String);
        OK(ok);
    }
    c = Ready(); [c go:nil]; [c.session second:CACurrentMediaTime() + 1799]; OK(c.session.state == MKIdle); // 映像が来ないまま20秒超
    c = Ready(); [c go:nil]; Arm(c); for (NSNumber *t in @[@1801, @14399]) { [c.session second:CACurrentMediaTime() + t.doubleValue]; OK(c.session.state == MKLive && c.session.armed); } // 以前の30分では止まらない
    [gLog removeAllObjects]; gKeys(@"tap", 1, 1); OK([Log() isEqual:@"tap 1,1"]); [c stop:nil]; // iPad が操作を休んでいた間も受付は続き、再開できる
    c = Ready(); [c go:nil]; Arm(c); gFakes = @[gFakes[0], Fake(2, @"KVM", -2560, 2560, 1440, 1)]; [c screensChanged:nil]; OK(c.session.state == MKLive && c.output.frame.origin.x == -2560); [c stop:nil]; // 位置だけの変化は追従
    c = Ready(); gLinkOK = NO; [c go:nil]; gFrame(gGood, @""); Spin(0.1); [c.session heartbeat]; Spin(0.1); // 受付に失敗したら帯なしの表示だけ
    OK(c.session.state == MKLive && !c.session.controlOn && Px(Shown(c), 2360, 520) == 0xFF0B0D10 && Px(Shown(c), 2267, 0) == 0xFFFF0000); [c stop:nil];
    c = Ready(); [c go:nil]; dispatch_async(dispatch_get_global_queue(0, 0), ^{ gFrame(gGood, @""); }); Wait(2, ^BOOL { return c.session.state == MKLive; }); OK(c.session.state == MKLive); [c stop:nil]; // 別スレッドからの映像
    c = Ready(); gFakes = @[gFakes[0]]; [c reloadScreens]; [c refresh]; OK(!c.goButton.enabled && c.previewButton.enabled); [c preview:nil]; // 出力なしのMac内確認
    OK([Log() isEqual:@"hub+"] && MKID(gBeganOn) == 1 && !(c.output.styleMask & NSWindowStyleMaskNonactivatingPanel)); gFrame(gGood, @""); OK(c.session.state == MKLive && Shown(c) == gGood);
    [c windowWillClose:[NSNotification notificationWithName:@"x" object:c.output]]; OK(c.session.state == MKIdle && [Log() isEqual:@"hub+ hub-"]);
}
static void virtualDisplay(void) {
    MKController *(^V)(void) = ^{ MKController *c = Ready(); [c.sources selectItemAtIndex:[c.sources indexOfItemWithRepresentedObject:kVirtualTag]]; c.confirm = ^BOOL { [gLog addObject:@"ask"]; return YES; };
        FakeScreen *v = Fake(9, @"MiniKVM Portrait Lab", 9000, 720, 988, 2); v.lab = YES; gVScreen = v; return c; };
    MKController *c = V(); gFakes = [gFakes arrayByAddingObject:gVScreen]; [c go:nil]; OK([Log() isEqual:@"ask vd+ link+ hub+"] && MKID(gBeganOn) == 9); Arm(c); OK(gLinkRole == 1);
    gKeys(@"claude", 0, 0); Wait(1, ^BOOL { return c.session.role == 3; }); OK([Log() isEqual:@"ask vd+ link+ hub+ hub- hub+"] && MKID(gBeganOn) == 9); // 切替では作り直さない
    [gLog removeAllObjects]; [c stop:nil]; OK([Log() isEqual:@"link- hub- vd-"] && c.session.cleaning); // 窓を戻してから片付ける
    gLeft = @[@9]; Wait(1, ^BOOL { return !c.session.cleaning; }); OK(c.session.residue && [c.session problem:[c makeRequest:YES]]); [gLog removeAllObjects]; [c go:nil]; OK(!gLog.count); // 残留中は作らず警告も出さない
    [c.sources selectItemAtIndex:0]; [c go:nil]; OK([Log() isEqual:@"link+ hub+"]); [c stop:nil]; // 実画面なら使える
    c = V(); c.confirm = ^BOOL { return NO; }; [c go:nil]; OK(!gLog.count && c.session.state == MKIdle);
    c = V(); gEnvMsg = @"画面がロックされています。"; [c go:nil]; OK(!gLog.count);
    c = V(); gVErr = [NSError errorWithDomain:@"t" code:1 userInfo:@{NSLocalizedDescriptionKey: @"作成不可"}]; [c go:nil]; OK([Log() isEqual:@"ask vd+ vd-"] && [c.session.message containsString:@"作成不可"]);
    c = V(); FakeScreen *x1 = Fake(9, @"MiniKVM Portrait Lab", 9000, 1440, 1976, 1); x1.lab = YES; gVScreen = x1; gFakes = [gFakes arrayByAddingObject:x1]; [c go:nil]; OK([Log() isEqual:@"ask vd+ vd-"]); // 申告の無い1倍は断る
    c = V(); gVScreen = x1; gOneX = YES; gFakes = [gFakes arrayByAddingObject:x1]; [c go:nil]; OK([gLog.lastObject isEqual:@"hub+"] && [c.session.scaleText containsString:@"1倍"]);
    [gLog removeAllObjects]; gFakes = @[gFakes[0], gFakes[1]]; [c.session second:CACurrentMediaTime()]; OK([Log() isEqual:@"link- hub- vd-"]); // 仮想画面の消失
    c = V(); gHold = YES; [c go:nil]; [c stop:nil]; [gLog removeAllObjects]; gLate(gVScreen, nil); OK(!gLog.count && c.session.state == MKIdle); // 停止後に遅れて準備完了
    c = V(); gFakes = [gFakes arrayByAddingObject:gVScreen]; [c go:nil]; [gLog removeAllObjects]; [c quit:nil]; OK([Log() isEqual:@"link- hub- vd-"]); Wait(1, ^BOOL { return [gLog.lastObject isEqual:@"quit"]; }); OK([Log() isEqual:@"link- hub- vd- quit"]);
    NSAlert *a = [c experimentAlert]; OK([a.buttons[0].keyEquivalent isEqual:@"\r"] && a.buttons[1].keyEquivalent.length == 0);
    c = Ready(); [c quit:nil]; OK([Log() isEqual:@"quit"]);
}
static void PanelPNG(MKController *c, NSString *dir, NSString *n, NSAppearanceName look) { // 画面へは出さず、ビューを直接描く
    c.panel.appearance = [NSAppearance appearanceNamed:look]; [c refresh]; NSView *v = c.panel.contentView; [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *b = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(v.bounds) * 2 pixelsHigh:(NSInteger)NSHeight(v.bounds) * 2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    b.size = v.bounds.size; [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:b];
    [c.panel.effectiveAppearance performAsCurrentDrawingAppearance:^{ [NSColor.windowBackgroundColor setFill]; NSRectFill(v.bounds); }]; [NSGraphicsContext restoreGraphicsState];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:b];
    OK([[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:n] atomically:YES]);
    OK(NSWidth(v.bounds) == kPanelW && v.fittingSize.width <= kPanelW + 0.5 && fabs(v.fittingSize.height - NSHeight(v.bounds)) <= 1); // 切れや余りが無い
}
static BOOL Fits(NSTextField *l) { return [l.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(l.frame), 9999)].height <= NSHeight(l.frame); }
static void status(NSString *dir) { // 左余白と操作パネルの受信状況
    MKController *c = Ready(); [c refresh]; OK(c.receiver.hidden && !c.statusLabel);
    [c go:nil]; NSTextField *l = c.statusLabel; NSString *(^T)(void) = ^{ [c refresh]; return l.stringValue; };
    OK(NSMinY(c.leftLabel.frame) >= NSMaxY(c.exitButton.frame) && NSMinY(l.frame) >= NSMaxY(c.leftLabel.frame) && NSMaxY(l.frame) <= VMY && NSMinX(l.frame) >= 0 && NSMaxX(l.frame) <= VOX);
    OK([T() containsString:@"受信キー  0\n有効な命令  0\n"] && [l.stringValue hasSuffix:@"情報なし"]); OK(!c.receiver.hidden && [c.receiver.stringValue containsString:@"情報なし"]);
    gHasScroll = YES; for (id v in @[NSNull.null, @"", @" \n ", @42]) { gScroll = v == NSNull.null ? nil : v; OK([T() hasSuffix:@"まだありません"]); }
    gScroll = @"下へ\n 送信済み "; gDowns = 1234567; gPackets = 123456; OK([T() hasSuffix:@"\n下へ 送信済み"] && Fits(l));
    OK([l.stringValue containsString:@"受信キー  1234567\n有効な命令  123456\n"]); OK([c.receiver.stringValue isEqual:@"受信キー 1234567 / 有効な命令 123456\n最後のスクロール: 下へ 送信済み"]);
    gScroll = [[@"" stringByPaddingToLength:46 withString:@"漢" startingAtIndex:0] stringByAppendingString:@"𠮷野家"]; OK([T() hasSuffix:@"漢…"] && Fits(l)); // 長くても枠内。文字の途中では切らない
    Arm(c); OK([c.leftLabel.stringValue hasSuffix:@"iPadから操作できます"] && Fits(c.leftLabel) && Fits(l)); PanelPNG(c, dir, @"panel-status.png", NSAppearanceNameAqua);
    gDowns++; [c.session second:CACurrentMediaTime()]; OK([l.stringValue containsString:@"1234568"]); // 毎秒の更新だけで数が進む
    NSView *v = c.output.contentView; NSRect m = NSMakeRect(0, 0, VOX, 560); NSBitmapImageRep *b = [v bitmapImageRepForCachingDisplayInRect:m]; [v cacheDisplayInRect:m toBitmapImageRep:b];
    OK([[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"status-margin.png"] atomically:YES]);
    c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; OK([l.stringValue isEqual:@"iPadからの受信\n停止中"] && c.receiver.hidden);
    [c stop:nil]; OK(!c.statusLabel && c.receiver.hidden && !c.session.downCount && !c.session.packetCount);
    c = Ready(); [c preview:nil]; OK(!c.statusLabel && c.receiver.hidden); [c stop:nil];
}
// 版の目印: 3 枚のすべての画素と周囲、向き、画面に出した時の重なりを、合成の定数を使わずに確かめる
static const uint32_t kMarkWant[3] = {0xFF00FFFF, 0xFFFFFF00, 0xFFFF00FF}; // 0.4.7。3枚目は 0.4.6 が水色 (0xFF00FFFF)、0.4.5 が黄 (0xFFFFFF00)、0.4.4 が白 (0xFFFFFFFF)、0.4.3 が赤 (0xFFFF0000)、0.4.2 が青 (0xFF0000FF)、0.4.1 が緑 (0xFF00FF00)
static BOOL MarkedAs(CGImageRef i, uint32_t flip, uint32_t result, uint32_t input) { // 版の目印と、その下の Haas の応答 (反転 / 結果)、音声入力の使用状況
    if (!i || CGImageGetWidth(i) != 2560 || CGImageGetHeight(i) != 1440) return NO;
    CFDataRef d = CGDataProviderCopyData(CGImageGetDataProvider(i)); const uint32_t *p = (const uint32_t *)CFDataGetBytePtr(d); size_t rb = CGImageGetBytesPerRow(i) / 4, bad = 0;
    for (int y = 992; y < 1440; y++) for (int x = 2268; x < 2560; x++) { BOOL in = x >= 2352 && x < 2416;
        bad += (p[y * rb + x] | 0xFF000000) != (in && y >= 1056 && y < 1200 ? kMarkWant[(y - 1056) / 48] : in && y >= 1248 && y < 1296 ? flip : in && y >= 1296 && y < 1344 ? result : in && y >= 1344 && y < 1392 ? input : 0xFF0B0D10); }
    CFRelease(d); return !bad;
}
// 実際の出力。使用状況の1枚は帯がある時だけ出て、TInput が 0 なので必ず不明の黒。帯が無ければ余白のまま
static BOOL MarkedWith(CGImageRef i, uint32_t flip, uint32_t result) { return i && MarkedAs(i, flip, result, Px(i, 2360, 520) == 0xFFFF00FF ? 0xFF101010 : 0xFF0B0D10); }
static BOOL Marked(CGImageRef i) { return MarkedWith(i, 0xFF101010, 0xFF101010); } // Haas の応答がまだ無い時
static void marker(NSString *dir) {
    for (int k = 0; k < 4 * 2 * 8 * 2; k++) { // 役割 (なしも含む)・鼓動・登録・短いスクロールのどれにも左右されない
        CGImageRef i = VPComposeImage(k % 2 ? gGood : NULL, NULL, k % 4, k / 4 % 2, k / 8 % 8, k / 64, 0); OK(MarkedAs(i, 0xFF101010, 0xFF101010, 0xFF0B0D10)); /* 使用状況は帯があっても描かない */ if (k % 64 > 3) { CGImageRelease(i); continue; }
        for (int b = 0; b < 3; b++) { int t = 1056 + b * 48; // 各枚の四隅
            OK(Px(i, 2352, t) == kMarkWant[b] && Px(i, 2415, t) == kMarkWant[b] && Px(i, 2352, t + 47) == kMarkWant[b] && Px(i, 2415, t + 47) == kMarkWant[b]); }
        OK(Px(i, 2351, 1056) == 0xFF0B0D10 && Px(i, 2416, 1199) == 0xFF0B0D10 && Px(i, 2352, 1055) == 0xFF0B0D10 && Px(i, 2415, 1200) == 0xFF0B0D10); CGImageRelease(i);
    }
    MKController *c = Ready(); [c go:nil]; OK(Marked(Shown(c))); // 映像が来る前
    Arm(c); OK(Marked(Shown(c)) && Px(Shown(c), 2360, 910) == 0xFFFF00FF); // 短いスクロールに未対応の Link でも出る
    gHasFlow = gFlow = YES; [c.session heartbeat]; Wait(2, ^BOOL { return Px(Shown(c), 2360, 910) == 0xFF00FFFF; }); OK(Marked(Shown(c)) && Px(Shown(c), 2360, 910) == 0xFF00FFFF);
    // 実際の出力窓の中身を描き、上下左右が入れ替わらず、文字やボタンにも隠れないことを見る
    NSView *v = c.output.contentView; NSRect a = v.bounds; OK(NSEqualRects(a, NSMakeRect(0, 0, 2560, 1440)) && NSEqualRects(c.surface.frame, a));
    for (NSView *s in v.subviews) if (s != c.surface) OK(NSMaxX(s.frame) <= 292 && NSMaxY(s.frame) <= 512);
    NSBitmapImageRep *b = [v bitmapImageRepForCachingDisplayInRect:a]; [v cacheDisplayInRect:a toBitmapImageRep:b]; double z = b.pixelsWide / 2560.;
    BOOL (^at)(double, double, uint32_t) = ^BOOL(double x, double y, uint32_t w) { NSColor *q = [b colorAtX:(NSInteger)((x + 0.5) * z) y:(NSInteger)((y + 0.5) * z)]; // 描かれた値そのもの。色空間の変換は挟まない
        return q && fabs(q.redComponent - ((w >> 16) & 255) / 255.) < 0.02 && fabs(q.greenComponent - ((w >> 8) & 255) / 255.) < 0.02 && fabs(q.blueComponent - (w & 255) / 255.) < 0.02; };
    for (int i = 0; i < 3; i++) for (int e = 0; e < 5; e++) OK(at(2352 + (const int[]){2, 61, 2, 61, 32}[e], 1056 + i * 48 + (const int[]){2, 2, 45, 45, 24}[e], kMarkWant[i]));
    OK(at(2384, 1272, 0xFF101010) && at(2384, 1320, 0xFF101010) && at(2384, 1368, 0xFF101010) && at(2384, 1224, 0xFF0B0D10) && at(2384, 1398, 0xFF0B0D10)); // まだ黒い Haas の応答と、不明の使用状況
    OK(at(2348, 1130, 0xFF0B0D10) && at(2420, 1130, 0xFF0B0D10) && at(2384, 1050, 0xFF0B0D10) && at(2384, 1206, 0xFF0B0D10) && at(128, 536, 0xFF00FFFF) && at(2384, 536, 0xFFFF00FF)); // 以前の目印と帯も元の位置
    OK([[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"output-044.png"] atomically:YES]);
    gKeys(@"web", 0, 0); Wait(1, ^BOOL { return c.session.role == 2; }); Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); OK(Px(Shown(c), 2360, 520) == 0xFF0B0D10 && Marked(Shown(c))); // 切替中
    Arm(c); c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); OK(Px(Shown(c), 2360, 520) == 0xFF0B0D10 && Marked(Shown(c))); // 表示のみ
    [c stop:nil]; c = Ready(); [c preview:nil]; gFrame(gGood, @""); OK(Shown(c) == gGood); [c stop:nil]; // Mac内の確認には何も描き足さない
}
static void haas(NSString *dir) { // iPadのキーの受け渡しと、Haas の応答
    const uint32_t B = 0xFF101010, W = 0xFFFFFFFF; __block MKController *c = Ready(); __block uint32_t flip = B, last = B; // 今見えているはずの応答
    OK(c.session.haasHold == 0.4); c.session.haasHold = 0.04; // 以下の same は、次の応答が出るはずの時間より長く待つ
    BOOL (^same)(void) = ^BOOL { Spin(0.1); return MarkedWith(Shown(c), flip, last); }; // しばらく待っても変わらない
    BOOL (^turned)(uint32_t) = ^BOOL(uint32_t color) { flip = flip == B ? W : B; last = color; Wait(2, ^BOOL { return MarkedWith(Shown(c), flip, last); }); return same(); }; // 1回だけ反転した
    void (^gone)(void) = ^{ Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); };
    void (^control)(BOOL) = ^(BOOL on) { c.controlBox.state = on ? NSControlStateValueOn : NSControlStateValueOff; [c toggleControl:nil]; };
    [c go:nil]; OK(gReplySets == 1 && gReplyReady); // 映像を始める前に渡しておく
    gKeys(@"padKey", 5, 1446); gKeys(@"padKey", 10, 1446); OK([Log() isEqual:@"link+ hub+"]); Arm(c); OK(same()); // 受け付ける前は渡さず、応答も出さない
    // 名前と番号はそのまま、1操作で1回だけ渡す
    [gLog removeAllObjects]; NSMutableArray *want = [NSMutableArray new];
    for (int x = 1; x <= 9; x++) { gKeys(@"padKey", x, 1446); [want addObject:[NSString stringWithFormat:@"padKey %d,1446", x]]; }
    for (int x = 12; x <= 18; x++) { gKeys(@"padKey", x, 1446); [want addObject:[NSString stringWithFormat:@"padKey %d,1446", x]]; } // ⌘C ⌘V ⌘X ⌘A ⌘Z 拡大 縮小
    Spin(0.05); [c.session heartbeat]; [c.session second:CACurrentMediaTime()]; OK([gLog isEqual:want]); gReply(1); OK(same() && [c.session.message containsString:@"iPadから操作できます"]); // 1〜9 と 12〜16 には応答が無い
    [gLog removeAllObjects];
    for (NSNumber *x in @[@-1, @0, @19, @20, @257, @1439, @1440]) gKeys(@"padKey", x.intValue, 1446);
    for (NSNumber *y in @[@-1, @0, @990, @1445, @1447, @1975, @1976, @3494]) { gKeys(@"padKey", 5, y.intValue); gKeys(@"padKey", 10, y.intValue); }
    for (NSString *a in @[@"padkey", @"PadKey", @"padKey ", @" padKey", @"padKey5", @"padKey\n", @"pad", @"key", @"Backspace"]) gKeys(a, 5, 1446);
    OK(!gLog.count && same()); gKeys(@"tap", 5, 1446); OK([Log() isEqual:@"tap 5,1446"]); // 同じ座標でも、普通の操作は位置のまま
    gInputOK = NO; gKeys(@"padKey", 5, 1446); OK([c.session.message containsString:@"キーを送れませんでした"] && same()); gInputOK = YES; gKeys(@"padKey", 5, 1446); OK([c.session.message containsString:@"iPadから操作できます"]);
    // 結果の7色。同じ結果が続いても毎回反転する。二度目の返事は数えない
    const uint32_t color[8] = {B, 0xFF00FF00, 0xFFFF0000, 0xFFFFFF00, 0xFFFF00FF, 0xFF00FFFF, 0xFF0000FF, 0xFFFFFFFF}; NSArray *say = @[@"", @"渡しました", @"起動していません", @"操作できませんでした", @"始められませんでした", @"前面にない", @"保護入力", @"処理中"];
    for (int k = 0; k < 14; k++) { int code = k / 2 + 1, x = k % 2 ? 11 : 10;
        [gLog removeAllObjects]; gKeys(@"padKey", x, 1446); OK([Log() isEqual:([NSString stringWithFormat:@"padKey %d,1446", x])] && same()); // 結果が来るまでは変えない
        gReply(code); OK(turned(color[code]) && [c.session.message containsString:say[(NSUInteger)code]] && c.session.state == MKLive && c.session.armed); gReply(code); gReply(1); OK(same() && gLog.count == 1);
        OK(Px(Shown(c), 2360, 520) == 0xFFFF00FF && Px(Shown(c), 2360, 620) == 0xFFFF0000 && Px(Shown(c), 2360, 810) == 0xFFFFFF00); // 帯と対応表示はそのまま
        if (k == 0) PNG(Shown(c), dir, @"haas-044.png");
    }
    gKeys(@"tap", 1, 1); OK([c.session.message containsString:@"iPadから操作できます"]);
    for (NSNumber *n in @[@0, @8, @16, @-1]) { gKeys(@"padKey", 10, 1446); gReply(n.intValue); gReply(1); OK(same()); } // 知らない値は出さない
    // 断られた時は App が出す。理由を持たない Hub (haasReply だけ) なら黄。後から結果が来ても重ねない
    for (int x = 10; x <= 11; x++) { gInputOK = NO; [gLog removeAllObjects]; gKeys(@"padKey", x, 1446); OK(gLog.count == 1 && turned(color[3]) && [c.session.message containsString:@"操作できませんでした"]); gReply(1); OK(same()); gInputOK = YES; }
    // 理由を持つ Hub: 断られた直後に1回だけ読む。5〜7 はその色と案内、それ以外は黄
    OK(!gWhyReads); gHasWhy = YES;
    for (NSNumber *n in @[@5, @6, @7, @7, @3, @0, @1, @2, @4, @8, @-1, @5]) for (int x = 10; x <= 11; x++) {
        int shows = n.intValue >= 5 && n.intValue <= 7 ? n.intValue : 3; gWhy = n.intValue; gInputOK = NO; [gLog removeAllObjects]; gKeys(@"padKey", x, 1446); gInputOK = YES; gWhy = 0; // 後で値が変わっても、断られた時の理由を出す
        OK([Log() isEqual:([NSString stringWithFormat:@"padKey %d,1446 why", x])] && turned(color[shows]) && [c.session.message containsString:say[(NSUInteger)shows]] && c.session.state == MKLive && c.session.armed);
        NSTextField *msg = [c valueForKey:@"_msg"]; [c.panel.contentView layoutSubtreeIfNeeded]; OK([msg.stringValue isEqual:c.session.message] && Fits(msg) && c.session.message.length <= 60); // 操作パネルにも短く全文が出る
        gReply(1); OK(same());
    }
    int reads = gWhyReads; gWhy = 6; gKeys(@"padKey", 10, 1446); gReply(5); OK(turned(color[5]) && gWhyReads == reads); // 受理された操作の結果は haasReply だけで決まる
    gInputOK = NO; gKeys(@"padKey", 5, 1446); gKeys(@"tap", 5, 5); gInputOK = YES; OK(same() && gWhyReads == reads); // 普通のキーと操作では読まない
    gKeys(@"tap", 1, 1); OK([c.session.message containsString:@"iPadから操作できます"]); gHasWhy = NO;
    gKeys(@"padKey", 10, 1446); gKeys(@"padKey", 11, 1446); gReply(1); OK(turned(color[1])); gReply(2); OK(turned(color[2])); // 続けて2つ
    gKeys(@"padKey", 10, 1446); dispatch_async(dispatch_get_global_queue(0, 0), ^{ gReply(4); }); OK(turned(color[4])); // 別スレッドからでも崩れない
    gReplyInside = YES; gKeys(@"padKey", 10, 1446); OK(turned(color[1])); gInputOK = NO; gKeys(@"padKey", 10, 1446); OK(turned(color[3])); gReplyInside = NO; gInputOK = YES;
    // ほぼ同時の応答: 切替を待つ間に取消が断られると、拒否が2つ続けて来る。1つずつ見せ、反転が打ち消し合って消えることが無い
    const uint32_t *tint = color; __block int turns = 0, seen = 0; __block double t0 = 0, shortest = 9; __block uint32_t was = flip; void (^image)(CGImageRef) = c.session.onImage; c.session.haasHold = 0.4;
    c.session.onImage = ^(CGImageRef i) { image(i); uint32_t f = Px(i, 2360, 1250); if (f == was) return; double t = CACurrentMediaTime(); if (turns++) shortest = MIN(shortest, t - t0); t0 = t; was = f; uint32_t p = Px(i, 2360, 1300); int k = 7; while (k && tint[k] != p) k--; seen = seen * 10 + k; }; // 見えた色の順
    gKeys(@"padKey", 10, 1446); gInputOK = NO; gKeys(@"padKey", 11, 1446); gInputOK = YES; gReply(3); Spin(1.2); OK(turns == 2 && seen == 33 && shortest > 0.3 && MarkedWith(Shown(c), flip, color[3])); last = color[3];
    for (int k = 0; k < 3; k++) gKeys(@"padKey", 10, 1446);
    gReply(1); gReply(3); gReply(1); Spin(1.6); OK(turns == 5 && seen == 33131 && shortest > 0.3); flip = flip == B ? W : B; last = color[1]; OK(same()); // 順も守る
    // 連打: 1回目の結果を待つ間に断られた分も、それぞれの理由を1つずつ順に見せ、最後に1回目の結果を出す
    turns = seen = 0; shortest = 9; gHasWhy = YES; gKeys(@"padKey", 10, 1446); gInputOK = NO; for (NSNumber *n in @[@7, @7, @5]) { gWhy = n.intValue; gKeys(@"padKey", n.intValue == 5 ? 11 : 10, 1446); } gInputOK = YES; gHasWhy = NO; gReply(6);
    Spin(2); OK(turns == 4 && seen == 7756 && shortest > 0.3); last = color[6]; OK(same()); turns = 5;
    gKeys(@"padKey", 10, 1446); gKeys(@"padKey", 10, 1446); gReply(1); gReply(2); Spin(0.1); control(NO); gone(); flip = flip == B ? W : B; last = color[1]; Spin(0.6); OK(turns == 6 && same()); // 待っていた2つ目は、受付を閉じたら出さない
    c.session.onImage = image; c.session.haasHold = 0.04; control(YES); Arm(c); OK(same());
    // 切替: 前の役割の結果は捨てる。切替の間も今の応答は消えず、反転もしない
    void (^old)(int) = gReply; gKeys(@"padKey", 10, 1446); gKeys(@"web", 0, 0); Wait(1, ^BOOL { return c.session.role == 2; }); OK(gReply != old && gReplySets == 2); old(1); gone(); OK(Px(Shown(c), 2360, 520) == 0xFF0B0D10 && same());
    [gLog removeAllObjects]; gKeys(@"padKey", 10, 1446); OK(!gLog.count); Arm(c); old(2); OK(same()); gKeys(@"padKey", 11, 1446); old(4); OK(same()); gReply(1); OK(turned(color[1]));
    // 受付を止めて再開: 前の受付の結果は出さず、次の結果と取り違えない
    gKeys(@"padKey", 10, 1446); control(NO); gReply(2); gone(); OK(same()); control(YES); Arm(c); OK(same());
    gKeys(@"padKey", 10, 1446); control(NO); gone(); control(YES); Arm(c); gKeys(@"padKey", 11, 1446); gReply(4); OK(same()); gReply(1); OK(turned(color[1]));
    // 停止した後の結果は捨て、次の出力は黒から始まる
    if (flip == B) { gKeys(@"padKey", 10, 1446); gReply(1); OK(turned(color[1])); }
    gKeys(@"padKey", 10, 1446); old = gReply; [c stop:nil]; NSString *m = c.session.message; old(1); Spin(0.05); OK(c.session.state == MKIdle && [c.session.message isEqual:m] && !c.output);
    [c go:nil]; flip = last = B; OK(Marked(Shown(c))); old(1); Arm(c); OK(same()); gKeys(@"padKey", 10, 1446); gReply(1); OK(turned(color[1])); [c stop:nil];
    // haasReply も lastHaasRefusal も無い古い Hub: 渡そうとも読もうともせず、断られれば黄
    c = Ready(); c.session.haasHold = 0.04; gHasHaas = NO; flip = last = B; [c go:nil]; Arm(c); OK(!gReplySets && !gReply && same()); gInputOK = NO; gKeys(@"padKey", 10, 1446); OK(turned(color[3])); gKeys(@"padKey", 5, 1446); OK(same() && !gWhyReads); [c stop:nil];
    // 理由だけを持つ Hub: haasReply が無くても理由は出す
    c = Ready(); c.session.haasHold = 0.04; gHasHaas = NO; gHasWhy = YES; gWhy = 7; flip = last = B; [c go:nil]; Arm(c); gInputOK = NO; gKeys(@"padKey", 11, 1446); OK(turned(color[7]) && !gReplySets); [c stop:nil];
    // 操作パネルの説明
    c = Ready(); [c refresh]; [c.panel.contentView layoutSubtreeIfNeeded]; NSTextField *h = c.keysHelp; OK(h.superview && !h.hidden && [h.stringValue containsString:@"Backspace"] && [h.stringValue containsString:@"Haasの録音の切替と取消"] && Fits(h));
}
static void burst(void) { // 矢印と削除の連打 (padBurst)。検証、順序、受付の条件、Haas の応答との区別
    // 仕様を直接並べた正しい値: 1打 6、2打 36、3打 216。これ以外の x と y はすべて断る
    NSMutableArray<NSNumber *> *good = [NSMutableArray new];
    for (int a = 1; a <= 6; a++) { [good addObject:@(a * 256)]; for (int b = 1; b <= 6; b++) { [good addObject:@(a * 256 + b * 16)]; for (int d = 1; d <= 6; d++) [good addObject:@(a * 256 + b * 16 + d)]; } }
    NSSet *all = [NSSet setWithArray:good]; OK(all.count == 258 && [all containsObject:@1365]); // Backspace 3連打は 0x555
    int wrong = 0; for (int x = -70000; x <= 70000; x++) wrong += MKBurstAction(@"padBurst", x, 1446) != [all containsObject:@(x)]; OK(!wrong);
    wrong = 0; for (NSNumber *x in good) for (NSNumber *y in @[@-1, @0, @1, @990, @1445, @1447, @1975, @5542, @(1446 + 65536), @INT_MIN, @INT_MAX]) wrong += MKBurstAction(@"padBurst", x.intValue, y.intValue); OK(!wrong);
    OK(!MKBurstAction(@"padBurst", INT_MIN, 1446) && !MKBurstAction(@"padBurst", INT_MAX, 1446) && !MKBurstAction(nil, 1365, 1446) && !MKBurstAction(@"padKey", 1365, 1446) && !MKPadAction(@"padBurst", 5, 1446) && !MKPointAction(@"padBurst"));

    const uint32_t B = 0xFF101010, W = 0xFFFFFFFF; MKController *c = Ready(); c.session.haasHold = 0.04;
    BOOL (^shows)(uint32_t, uint32_t) = ^BOOL(uint32_t flip, uint32_t result) { Wait(1, ^BOOL { return MarkedWith(Shown(c), flip, result); }); Spin(0.1); return MarkedWith(Shown(c), flip, result); };
    void (^control)(BOOL) = ^(BOOL on) { c.controlBox.state = on ? NSControlStateValueOn : NSControlStateValueOff; [c toggleControl:nil]; };
    void (^gone)(void) = ^{ Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); };
    // 受け付ける前: 映像が無い、映像だけ、帯だけ。後からまとめて届くことも無い
    [c go:nil]; gKeys(@"padBurst", 0x555, 1446); gFrame(gGood, @""); gKeys(@"padBurst", 0x555, 1446); Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFFFF00FF; }); Spin(0.05); OK(!c.session.armed); gKeys(@"padBurst", 0x555, 1446);
    OK([Log() isEqual:@"link+ hub+"]); [c.session heartbeat]; Wait(2, ^BOOL { return c.session.armed; }); OK(c.session.armed && [Log() isEqual:@"link+ hub+"]);
    // 1つの操作のまま、その場で、順に、1回ずつ。単発の padKey と混ぜても入れ替わらず、画面の更新も起こさない
    [gLog removeAllObjects]; NSMutableArray *want = [NSMutableArray new]; __block int redraws = 0; void (^change)(void) = c.session.onChange; c.session.onChange = ^{ redraws++; change(); };
    for (NSNumber *x in good) { gKeys(@"padBurst", x.intValue, 1446); [want addObject:[NSString stringWithFormat:@"padBurst %@,1446", x]]; int k = x.intValue % 6 + 1; gKeys(@"padKey", k, 1446); [want addObject:[NSString stringWithFormat:@"padKey %d,1446", k]]; }
    for (int i = 0; i < 300; i++) { gKeys(@"padBurst", 0x555, 1446); [want addObject:@"padBurst 1365,1446"]; } // 同じ連打が続いても捨てない
    OK([gLog isEqual:want] && !redraws); Spin(0.05); [c.session heartbeat]; [c.session second:CACurrentMediaTime()]; OK([gLog isEqual:want]); c.session.onChange = change; // 溜めず、繰り返さない
    // 正しくない値は Hub へ渡さない: 桁に +8 が残る、穴、1〜6 以外、余分な桁、padKey の番号、Enter / Esc / Tab / Haas を含む束
    [gLog removeAllObjects];
    for (NSNumber *x in @[@-1, @0, @1, @5, @10, @11, @0x055, @0x005, @0x501, @0x506, @0x5D5, @0xD55, @0x5DD, @0x558, @0x700, @0x755, @0x575, @0x557, @0x570, @0x800, @0x900, @0xA00, @0xB00, @0x5A0, @0x55A, @0xFFF, @0x1555, @0x5555, @0x10555, @(0x555 - 65536)]) gKeys(@"padBurst", x.intValue, 1446);
    for (NSNumber *y in @[@-1, @0, @1445, @1447, @1976]) gKeys(@"padBurst", 0x555, y.intValue);
    for (NSString *a in @[@"padburst", @"PadBurst", @"padBurst ", @" padBurst", @"padBurst\n", @"padBurst5", @"padBursts", @"burst", @"padKey"]) gKeys(a, 0x555, 1446);
    OK(!gLog.count && c.session.state == MKLive && c.session.armed); gKeys(@"tap", 0x555, 1446); OK([Log() isEqual:@"tap 1365,1446"]); // 同じ座標でも、普通の操作は位置のまま
    // Haas とは無関係: 受理されても結果を待たず、断られても応答を出さず、理由も読まない
    gHasWhy = YES; gWhy = 7; gKeys(@"padBurst", 0x555, 1446); gReply(1); OK(shows(B, B));
    gInputOK = NO; [gLog removeAllObjects]; for (NSNumber *x in @[@0x100, @0x555, @0x666, @0x5A0]) gKeys(@"padBurst", x.intValue, 1446); OK([Log() isEqual:@"padBurst 256,1446 padBurst 1365,1446 padBurst 1638,1446"] && !gWhyReads);
    OK([c.session.message containsString:@"キーを送れませんでした"] && c.session.state == MKLive && c.session.armed && shows(B, B)); gInputOK = YES; gKeys(@"padBurst", 0x500, 1446); OK([c.session.message containsString:@"iPadから操作できます"]);
    // Haas の結果を待つ間に連打しても、結果は Haas の1回だけに付く。Haas が断られた理由も取り違えない
    gKeys(@"padKey", 10, 1446); gKeys(@"padBurst", 0x555, 1446); gInputOK = NO; gKeys(@"padBurst", 0x660, 1446); gInputOK = YES; OK(shows(B, B)); gReply(1); OK(shows(W, 0xFF00FF00)); gReply(2); gReply(2); OK(shows(W, 0xFF00FF00) && !gWhyReads);
    gInputOK = NO; gKeys(@"padBurst", 0x555, 1446); gKeys(@"padKey", 11, 1446); gKeys(@"padBurst", 0x555, 1446); gInputOK = YES; OK(gWhyReads == 1 && shows(B, 0xFFFFFFFF)); gHasWhy = NO;
    // 切替中は捨て、前の受付のつもりの連打を新しい窓へ後から流さない
    gKeys(@"web", 0, 0); Wait(1, ^BOOL { return c.session.role == 2; }); [gLog removeAllObjects]; gKeys(@"padBurst", 0x555, 1446); gFrame(gGood, @""); gKeys(@"padBurst", 0x555, 1446); gone(); OK(!gLog.count && !c.session.armed);
    Arm(c); Spin(0.05); OK(c.session.armed && !gLog.count); gKeys(@"padBurst", 0x340, 1446); OK([Log() isEqual:@"padBurst 832,1446"]);
    // 受付を止めた後と、前の受付からの遅れた連打。再開しても確かめ直すまでは渡さない
    void (^old)(NSString *, int, int) = gKeys; control(NO); [gLog removeAllObjects]; old(@"padBurst", 0x555, 1446); gone(); control(YES); OK([Log() isEqual:@"link+"]); [gLog removeAllObjects]; old(@"padBurst", 0x555, 1446); gKeys(@"padBurst", 0x555, 1446); OK(!gLog.count && !c.session.armed);
    Arm(c); old(@"padBurst", 0x555, 1446); OK(!gLog.count); gKeys(@"padBurst", 0x555, 1446); OK([Log() isEqual:@"padBurst 1365,1446"]);
    // 停止、窓が閉じた、ロックの後は渡さない
    [c stop:nil]; [gLog removeAllObjects]; gKeys(@"padBurst", 0x555, 1446); Spin(0.03); OK(!gLog.count && c.session.state == MKIdle);
    for (int k = 0; k < 2; k++) { MKController *d = Ready(); [d go:nil]; Arm(d); if (k) gHubError(@"窓が閉じました。"); else { gEnvMsg = @"画面がロックされています。"; [d.session second:CACurrentMediaTime()]; } [gLog removeAllObjects]; gKeys(@"padBurst", 0x555, 1446); Spin(0.03); OK(!gLog.count && d.session.state == MKIdle); }
}
static double Widest(NSTextField *l) { // 折り返さない時の最も長い行の幅
    double w = 0; for (NSString *s in [l.stringValue componentsSeparatedByString:@"\n"]) w = MAX(w, ceil([s sizeWithAttributes:@{NSFontAttributeName: l.font}].width)); return w;
}
static void version(NSString *dir) { // 版の表示、残り時間、4時間の案内
    NSString *src = [@__FILE__ stringByDeletingLastPathComponent]; NSDictionary *p = [NSDictionary dictionaryWithContentsOfFile:[src stringByAppendingPathComponent:@"Info.plist"]];
    OK([kVersion isEqual:@"0.4.7"] && [p[@"CFBundleShortVersionString"] isEqual:kVersion] && [p[@"CFBundleVersion"] isEqual:@"12"] && [p[@"CFBundleIdentifier"] isEqual:@"local.minikvm.portrait"]);
    const double t[9] = {14400, 14399.2, 14399, 3600, 3599.5, 3599, 59, 0, -5}; NSArray *w = @[@"4:00:00", @"4:00:00", @"3:59:59", @"1:00:00", @"1:00:00", @"0:59:59", @"0:00:59", @"0:00:00", @"0:00:00"];
    for (int i = 0; i < 9; i++) OK([MKClock(t[i]) isEqual:w[i]]);
    OK([MKSpan(14400) isEqual:@"4時間"] && [MKSpan(1800) isEqual:@"30分"] && [MKSpan(5400) isEqual:@"90分"]);
    MKController *c = Ready(); OK(c.session.limit == 14400 && [c.panel.title isEqual:@"MiniKVM Portrait v0.4.7"]);
    BOOL told = NO; for (NSView *v in c.panel.contentView.subviews) if ([v isKindOfClass:NSTextField.class]) { NSString *s = ((NSTextField *)v).stringValue; told |= [s containsString:@"4時間で自動停止します"]; OK(![s containsString:@"30分"]); } OK(told);
    // 題名は、閉じるなどのボタンを除いた幅に収まる
    double tw = [c.panel.title sizeWithAttributes:@{NSFontAttributeName: [NSFont titleBarFontOfSize:0]}].width; OK(tw < kPanelW - 2 * NSMaxX([c.panel standardWindowButton:NSWindowZoomButton].frame));
    NSString *(^texts)(void) = ^{ NSMutableArray *a = [NSMutableArray new]; for (NSView *v in c.panel.contentView.subviews) if ([v isKindOfClass:NSTextField.class]) [a addObject:((NSTextField *)v).stringValue]; return [a componentsJoinedByString:@"\n"]; };
    NSTextField *l; BOOL (^room)(void) = ^BOOL { [c refresh]; NSTextField *x = c.leftLabel; return Fits(x) && Widest(x) <= NSWidth(x.frame) - 4 && [x.stringValue hasPrefix:@"MiniKVM Portrait v0.4.7\n"]; };
    [c go:nil]; l = c.leftLabel; OK(room() && [l.stringValue containsString:@"\n残り 4:00:00\n"] && [l.stringValue hasSuffix:@"操作の準備中"]);
    for (int r = 1; r <= 3; r++) { // どの役割・状態でも余白の枠と操作パネルに収まる
        if (r > 1) { gKeys(r == 2 ? @"web" : @"claude", 0, 0); Wait(1, ^BOOL { return c.session.role == r; }); OK(room()); Wait(2, ^BOOL { return Px(Shown(c), 2360, 520) == 0xFF0B0D10; }); } // 前の役割の帯が消えてから確かめ直す
        Arm(c); gFrame(gGood, @"縮小 元画素2880×3952"); OK(c.session.role == r && room() && [l.stringValue hasSuffix:@"iPadから操作できます"]); PanelPNG(c, dir, @"panel-044.png", NSAppearanceNameAqua);
    }
    [c.session second:CACurrentMediaTime() + 3661]; OK([l.stringValue containsString:@"\n残り 2:58:"] && room() && [texts() containsString:@"残り 2:58:"]);
    [c.session second:CACurrentMediaTime() + 14390]; OK([l.stringValue containsString:@"\n残り 0:00:"] && room());
    [c.session second:CACurrentMediaTime()]; NSView *v = c.output.contentView; NSRect m = NSMakeRect(0, 0, VOX, 560); NSBitmapImageRep *b = [v bitmapImageRepForCachingDisplayInRect:m]; [v cacheDisplayInRect:m toBitmapImageRep:b];
    OK([[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"margin-044.png"] atomically:YES]);
    c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; OK(room() && [l.stringValue hasSuffix:@"表示のみ"]); [c stop:nil];
}
static void suspends(void) { // 休止・消灯・ユーザ切替・終了の実際の通知で、受付を解き、窓を戻し、出力を閉じる。通知はこのプロセスの中だけに流す
    NSNotificationCenter *w = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *n in @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceWillSleepNotification, NSWorkspaceSessionDidResignActiveNotification, @"screens", @"quit"]) {
        MKController *c = Ready(); [c observe]; [c go:nil]; Arm(c); OK(c.session.armed); [gLog removeAllObjects];
        if ([n isEqual:@"screens"]) { gFakes = @[gFakes[0]]; [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp]; }
        else if ([n isEqual:@"quit"]) [c quit:nil];
        else [w postNotificationName:n object:NSWorkspace.sharedWorkspace];
        OK(c.session.state == MKIdle && [Log() isEqual:[n isEqual:@"quit"] ? @"link- hub- quit" : @"link- hub-"] && !c.output && !c.session.controlOn && gLinkRole == 0);
        [gLog removeAllObjects]; gKeys(@"tap", 1, 1); gKeys(@"web", 0, 0); [c.session heartbeat]; Spin(0.02); OK(!gLog.count && c.session.state == MKIdle); // 勝手に再開しない
        [w removeObserver:c]; [NSNotificationCenter.defaultCenter removeObserver:c]; [NSDistributedNotificationCenter.defaultCenter removeObserver:c]; [c applicationWillTerminate:[NSNotification notificationWithName:@"x" object:nil]];
    }
}
@interface SpyWindow : NSWindow // 何が呼ばれたかだけを残し、画面へは出さない
@property (nonatomic) BOOL shown, here;
@property (nonatomic) NSRect at; // 頼まれた位置
@end
@implementation SpyWindow
- (BOOL)isVisible { return self.shown; }
- (BOOL)isOnActiveSpace { return self.here; }
- (void)setFrameOrigin:(NSPoint)p { [gLog addObject:@"move"]; self.at = (NSRect){p, self.frame.size}; } // 代役の画面は実在しないので、頼まれた位置だけを残す
- (void)orderFrontRegardless { [gLog addObject:@"front"]; }
- (void)orderFront:(id)x { [gLog addObject:@"orderFront"]; }
- (void)orderOut:(id)x { [gLog addObject:@"out"]; }
- (void)makeKeyWindow { [gLog addObject:@"key"]; }
- (void)makeMainWindow { [gLog addObject:@"main"]; }
- (void)makeKeyAndOrderFront:(id)x { [gLog addObject:@"keyFront"]; }
@end
static void remoteStop(MKController *c) { gKeys(@"stop", 0, 0); Wait(1, ^BOOL { return c.session.state == MKIdle; }); }
static void expire(MKController *c) { [c.session second:CACurrentMediaTime() + 14401]; }
static void comeback(void) { // iPadからの停止と時間切れの後だけ、操作パネルをKVMの画面へ出す
    MKController *(^Go)(void) = ^{ MKController *c = Ready(); gWatch = c; [c.panel setFrameOrigin:NSMakePoint(100, 100)]; [c go:nil]; Arm(c); [gLog removeAllObjects]; return c; };
    const NSRect kvm = NSMakeRect(1512, 0, 2560, 1440); MKController *c;
    for (int k = 0; k < 2; k++) {
        c = Go(); if (k) expire(c); else remoteStop(c);
        OK(gRaised == 1 && gRaisedWin == c.panel && gRaisedClean && [gRaisedLog isEqual:@"link- hub-"]); // 窓を戻し、出力を閉じた後に一度だけ
        OK(NSContainsRect(kvm, gRaisedAt) && fabs(NSMidX(gRaisedAt) - NSMidX(kvm)) <= 1 && fabs(NSMidY(gRaisedAt) - NSMidY(kvm)) <= 1);
        OK([c.session.message isEqual:k ? @"4時間たったため自動停止しました。" : @"iPadから停止しました。"] && c.goButton.enabled);
        Spin(0.1); [c.session second:CACurrentMediaTime()]; [c screensChanged:nil]; [c refresh]; OK(gRaised == 1 && [Log() isEqual:@"link- hub-"] && c.session.state == MKIdle); // 勝手に始めず、後からもう一度出ることもない
        [NSApp sendAction:c.goButton.action to:c.goButton.target from:c.goButton]; OK([Log() isEqual:@"link- hub- link+ hub+"] && c.session.state == MKPreparing); [c stop:nil]; OK(gRaised == 1); // 押せば始まる
    }
    // 位置: 収まっていれば動かさない。メニューバーとDockを避け、負の座標の画面でもはみ出さない
    c = Go(); [c.panel setFrameOrigin:NSMakePoint(1600, 200)]; double y = NSMaxY(c.panel.frame); remoteStop(c); OK(gRaised == 1 && NSMinX(gRaisedAt) == 1600 && fabs(NSMaxY(gRaisedAt) - y) < 1); // 高さは文の長さで変わるので上端で比べる
    c = Go(); FakeScreen *b = Fake(2, @"KVM", -2560, 2560, 1440, 1); b.bar = 25; b.dock = 80; gFakes = @[gFakes[0], b]; [c.panel setFrameOrigin:NSMakePoint(-2000, 10)]; expire(c); OK(gRaised == 1 && NSContainsRect(NSMakeRect(-2560, 80, 2560, 1335), gRaisedAt));
    NSPoint p = MKPanelOrigin(NSMakeRect(0, 0, 500, 700), NSMakeRect(100, 50, 400, 600)); OK(p.x == 100 && p.y == -50); // 入りきらなければ左上を見せる
    c = Go(); c.controlBox.state = NSControlStateValueOff; [c toggleControl:nil]; expire(c); OK(gRaised == 1); // 表示だけの出力でも時間切れなら出す
    // 出してはいけない停止
    NSArray<void (^)(MKController *)> *never = @[
        ^(MKController *x) { [x stop:nil]; }, ^(MKController *x) { Clicks(x.exitButton); }, ^(MKController *x) { [x suspended:nil]; }, ^(MKController *x) { gHubError(@"窓が閉じました。"); },
        ^(MKController *x) { gEnvMsg = @"画面がロックされています。"; [x.session second:CACurrentMediaTime()]; }, // ロック
        ^(MKController *x) { gEnvMsg = @"画面がロックされています。"; remoteStop(x); }, ^(MKController *x) { gEnvMsg = @"このユーザの画面が操作中ではありません。"; expire(x); }, // 停止と同時のロックやユーザ切替
        ^(MKController *x) { gFakes = @[gFakes[0]]; [x screensChanged:nil]; }, ^(MKController *x) { gFakes = @[gFakes[0]]; remoteStop(x); }, ^(MKController *x) { gFakes = @[gFakes[0]]; expire(x); }, // 出力先が外れた
        ^(MKController *x) { gFakes = @[gFakes[0], Fake(7, @"別のKVM", 1512, 2560, 1440, 1)]; remoteStop(x); }, // 同じ大きさの別の画面
        ^(MKController *x) { gFakes = @[gFakes[0], Fake(2, @"KVM", 1512, 1920, 1080, 1)]; expire(x); }, ^(MKController *x) { ((FakeScreen *)gFakes[1]).lab = YES; remoteStop(x); },
        ^(MKController *x) { gHubThrows = YES; remoteStop(x); }, ^(MKController *x) { gHubThrows = YES; expire(x); }, // 窓を戻せたか分からない
        ^(MKController *x) { gKeys(@"stop", 0, 0); [x suspended:nil]; }, // 停止の合図が届く前にロックされた
        ^(MKController *x) { [x quit:nil]; }, ^(MKController *x) { gKeys(@"stop", 0, 0); [x quit:nil]; }, ^(MKController *x) { [x applicationWillTerminate:[NSNotification notificationWithName:@"x" object:nil]]; }];
    for (void (^f)(MKController *) in never) {
        c = Go(); NSPoint was = c.panel.frame.origin; double top = NSMaxY(c.panel.frame); f(c); Spin(0.03);
        BOOL ok = c.session.state == MKIdle && !gRaised && c.panel.frame.origin.x == was.x && fabs(NSMaxY(c.panel.frame) - top) < 1; // 高さは文の長さで変わるので上端で比べる
        if (!ok) fprintf(stderr, "never case %lu\n", (unsigned long)[never indexOfObject:f]);
        OK(ok); gEnvMsg = nil; gHubThrows = NO; [c refresh]; [c screensChanged:nil]; Spin(0.02); OK(!gRaised); // 事情が解けても、後からは出さない
    }
    c = Ready(); gWatch = c; [c go:nil]; [c.session second:CACurrentMediaTime() + 21]; OK(c.session.state == MKIdle && !gRaised); // 映像が届かない失敗
    c = Ready(); gWatch = c; [c preview:nil]; gFrame(gGood, @""); expire(c); OK(c.session.state == MKIdle && !gRaised); // Mac内の確認
    for (int k = 0; k < 2; k++) { // 仮想画面の実験
        c = Ready(); gWatch = c; [c.sources selectItemAtIndex:[c.sources indexOfItemWithRepresentedObject:kVirtualTag]]; c.confirm = ^BOOL { return YES; };
        FakeScreen *v = Fake(9, @"MiniKVM Portrait Lab", 9000, 720, 988, 2); v.lab = YES; gVScreen = v; gFakes = [gFakes arrayByAddingObject:v];
        [c go:nil]; Arm(c); OK(c.session.armed && c.session.request.useVirtual); if (k) expire(c); else remoteStop(c); Spin(0.1); OK(c.session.state == MKIdle && !gRaised);
    }
    // 終了の確認中と、動いている間は、直接呼ばれても出さない
    c = Go(); MKRequest *r = c.session.request; [c bringBack:r]; OK(!gRaised); [c stop:nil];
    [c setValue:@YES forKey:@"_quitting"]; [c bringBack:r]; OK(!gRaised); [c setValue:@NO forKey:@"_quitting"]; [c bringBack:r]; OK(gRaised == 1);
    // 出し方: 前へ出すだけ。キーウィンドウにもアプリの切替にもしない
    __block int activated = 0; NSMutableArray *undo = [NSMutableArray new];
    for (NSString *n in @[@"activateIgnoringOtherApps:", @"activate"]) {
        Method m = class_getInstanceMethod(NSApplication.class, NSSelectorFromString(n)); if (!m) continue;
        IMP old = method_setImplementation(m, imp_implementationWithBlock(^(id s) { activated++; })); [undo addObject:^{ method_setImplementation(m, old); }];
    }
    SpyWindow *w = [[SpyWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]; w.releasedWhenClosed = NO; [gLog removeAllObjects];
    FakeScreen *s = Fake(2, @"KVM", 1512, 2560, 1440, 1); NSRect old = w.frame; w.shown = w.here = YES; MKRaise(w, s); OK(!gLog.count && NSEqualRects(w.frame, old)); gHeadless = NO; // テスト中は本物を呼んでも動かず、出ない。ここから先は記録するだけの窓にしか使わない
    MKRaise(w, s); OK([Log() isEqual:@"move front"] && NSContainsRect(kvm, w.at)); [gLog removeAllObjects]; // 位置を決めてから出す
    w.here = NO; MKRaise(w, s); OK([Log() isEqual:@"out move front"]); [gLog removeAllObjects]; w.shown = NO; MKRaise(w, s); OK([Log() isEqual:@"move front"]);
    gHeadless = YES; w.shown = NO; for (void (^u)(void) in undo) u(); OK(!activated && !NSApp.active && !NSApp.keyWindow);
}
static void panel(NSString *dir) {
    Reset(); gHaveSC = gHaveAX = NO; MKController *c = [MKController new]; PanelPNG(c, dir, @"panel-permission.png", NSAppearanceNameAqua);
    Reset(); c = [MKController new]; PanelPNG(c, dir, @"panel-default.png", NSAppearanceNameAqua);
    c = Ready(); PanelPNG(c, dir, @"panel-ready.png", NSAppearanceNameAqua);
    [c go:nil]; Arm(c); PanelPNG(c, dir, @"panel-live-dark.png", NSAppearanceNameDarkAqua); [c stop:nil];
}
int main(int n, char **v) {
    @autoreleasepool {
        gHeadless = YES; [NSApplication sharedApplication]; NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
        gScreens = TScreens; gFacts = TFacts; gEnv = TEnv; gSupport = TSupport; gLab = TLab; gSC = TSC; gAX = TAX; gAskSC = TAskSC; gAskAX = TAskAX; gRaise = TRaise; gInput = TInput;
        NSString *dir = n > 1 ? @(v[1]) : @"."; gGood = Img(VPW, VPH);
        geometry(dir); screens(); choices(); defaults(); flow(); live(dir); failures(); virtualDisplay(); status(dir); marker(dir); haas(dir); burst(); version(dir); suspends(); comeback(); panel(dir);
        for (NSWindow *w in NSApp.windows) OK(!w.visible);
        printf("%s 成功 %d 失敗 %d\n", gFail ? "NG" : "OK", gPass, gFail);
    }
    return gFail ? 1 : 0;
}
