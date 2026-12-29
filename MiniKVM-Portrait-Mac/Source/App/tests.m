#define MK_TESTING 1
#import "main.m"
static int gFail, gPass;
#define OK(c) do { if (c) gPass++; else { gFail++; fprintf(stderr, "NG %d: %s\n", __LINE__, #c); } } while (0)

// ---- 代役: 呼び出し順を gLog へ残す。実際の窓・画面・許可・ホットキーには触れない
static NSMutableArray<NSString *> *gLog; static NSArray *gChoices; static NSDictionary *gBegan; static NSScreen *gBeganOn;
static void (^gFrame)(CGImageRef, NSString *); static void (^gHubError)(NSString *); static BOOL gInputOK = YES, gLinkOK = YES, gHubThrows;
static void (^gKeys)(NSString *, int, int); static int gLinkRole = -1;
static NSUInteger gDowns, gPackets; static BOOL gHasScroll; static id gScroll; // gHasScroll=NO の間は scrollStatus の無い Hub
static BOOL gHasFlow, gFlow; // gHasFlow=NO の間は flowAvailable の無い古い Link
static NSScreen *gVScreen; static NSError *gVErr; static BOOL gOneX, gHold; static void (^gLate)(NSScreen *, NSError *);
@implementation MKHub
- (NSArray *)choices { return gChoices; }
- (void)begin:(NSDictionary *)c screen:(NSScreen *)s frame:(void (^)(CGImageRef, NSString *))f error:(void (^)(NSString *))e { [gLog addObject:@"hub+"]; gBegan = c; gBeganOn = s; gFrame = f; gHubError = e; }
- (BOOL)input:(NSString *)a x:(int)x y:(int)y { [gLog addObject:[NSString stringWithFormat:@"%@ %d,%d", a, x, y]]; return gInputOK; }
- (void)stop { [gLog addObject:@"hub-"]; if (gHubThrows) [NSException raise:@"t" format:@"t"]; }
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(scrollStatus) ? gHasScroll : [super respondsToSelector:s]; }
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
@property (nonatomic) NSRect f; @property (nonatomic) CGFloat s; @property (nonatomic) unsigned n; @property (nonatomic) BOOL lab; @property (nonatomic, copy) NSString *t;
@end
@implementation FakeScreen
- (NSRect)frame { return self.f; }
- (NSRect)visibleFrame { return self.f; }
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
    gDowns = gPackets = 0; gHasScroll = NO; gScroll = nil; gHasFlow = gFlow = NO;
    gVErr = nil; gOneX = gHold = NO; gLate = nil; gEnvMsg = nil; gLeft = nil; gHaveSC = gHaveAX = YES;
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
    VPCompose(s, z, 0, 0, 7, YES); // 帯なしなら対応表示も出さない
    size_t bad = 0; for (int v = 0; v < VPH; v++) for (int u = 0; u < VPW; u++) bad += z[(size_t)u * VOW + 2267 - v] != (s[(size_t)v * VPW + u] | 0xFF000000);
    OK(bad == 0);
    bad = 0; for (int y = 0; y < VOH; y++) for (int x = 0; x < VOW; x++) { // 余白は目印以外すべて同じ暗色。帯なしの時は右に何も無い
        if (x >= 292 && x < 2268) continue;
        uint32_t e = x >= 96 && x < 160 && y >= 512 && y < 896 ? L[(y - 512) / 48] : 0xFF0B0D10; bad += z[(size_t)y * VOW + x] != e; }
    OK(bad == 0);
    const uint32_t M[8] = {0xFF000000, 0xFFFF0000, 0xFF00FF00, 0xFFFFFF00, 0xFF0000FF, 0xFFFF00FF, 0xFF00FFFF, 0xFFFFFFFF}; // bit0 Rex=赤, bit1 Chrome=緑, bit2 Claude=青
    for (int k = 0; k < 3 * 2 * 8 * 2; k++) { // 役割・鼓動・登録・短いスクロールの全組み合わせ。帯は従来のまま、増えるのは 4 枚だけ
        int role = k % 3 + 1, beat = k / 3 % 2, mask = k / 6 % 8, flow = k / 48;
        VPCompose(s, d, role, beat, mask, flow); const uint32_t S[5] = {0xFFFF00FF, 0xFF00FFFF, R[role], beat ? 0xFF101010 : 0xFFFFFFFF, 0xFF00FFFF};
        const uint32_t E[4] = {0xFFFFFF00, M[mask], flow ? 0xFF00FFFF : 0xFFFF00FF, 0xFFFFFF00};
        bad = 0; for (int y = 0; y < VOH; y++) for (int x = 0; x < VOW; x++) { BOOL in = x >= 2352 && x < 2416;
            uint32_t e = in && y >= 512 && y < 752 ? S[(y - 512) / 48] : in && y >= 800 && y < 992 ? E[(y - 800) / 48] : z[(size_t)y * VOW + x]; bad += d[(size_t)y * VOW + x] != e; }
        OK(bad == 0);
    }
    VPCompose(s, d, 4, 0, 7, YES); OK(!memcmp(d, z, n * 4)); VPCompose(s, d, -1, 0, 7, YES); OK(!memcmp(d, z, n * 4));
    free(d); free(z); free(s);
    CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3); double t0 = CACurrentMediaTime(); CGImageRef o = NULL;
    for (int i = 0; i < 10; i++) { CGImageRelease(o); o = VPComposeImage(gGood, p3, 2, i, 7, YES); }
    printf("合成 %.1f ms/枚\n", (CACurrentMediaTime() - t0) * 100); CGColorSpaceRelease(p3);
    OK(Px(o, 2267, 0) == 0xFFFF0000 && Px(o, 2267, 1439) == 0xFF00FF00 && Px(o, 292, 0) == 0xFF0000FF && Px(o, 292, 1439) == 0xFFFFFF00);
    OK(Px(o, 2360, 640) == 0xFF00FF00); CGImageRelease(o);
    const char *names[4] = {"none", "rex", "web", "claude"};
    for (int r = 0; r <= 3; r++) { CGImageRef i = VPComposeImage(gGood, NULL, r, 0, 5, YES); PNG(i, dir, [NSString stringWithFormat:@"transport-%s.png", names[r]]); CGImageRelease(i); }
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
    OK([gLog isEqual:want]); [gLog removeAllObjects];
    for (NSString *a in @[@"flow", @"flow16", @"flow-1", @"flow00", @"flow01", @"flow015", @"flow1 ", @" flow1", @"flow1\n", @"flow1.0", @"flow+1", @"Flow1", @"FLOW1", @"flowA", @"flow１", @"flow1flow1", @"up0", @"tap1", @""]) gKeys(a, 45, 61);
    gKeys(@"flow3", 1440, 0); gKeys(@"flow3", 0, 1976); gKeys(@"flow3", -1, 0); gKeys(@"flow3", 0, -1); OK(!gLog.count);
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
        ^(MKController *x) { [x.session second:CACurrentMediaTime() + 1801]; }, ^(MKController *x) { gEnvMsg = @"画面がロックされています。"; [x.session second:CACurrentMediaTime()]; },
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
    c = Ready(); [c go:nil]; Arm(c); [c.session second:CACurrentMediaTime() + 1799]; OK(c.session.state == MKLive); [c stop:nil];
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
static void panel(NSString *dir) {
    Reset(); gHaveSC = gHaveAX = NO; MKController *c = [MKController new]; PanelPNG(c, dir, @"panel-permission.png", NSAppearanceNameAqua);
    Reset(); c = [MKController new]; PanelPNG(c, dir, @"panel-default.png", NSAppearanceNameAqua);
    c = Ready(); PanelPNG(c, dir, @"panel-ready.png", NSAppearanceNameAqua);
    [c go:nil]; Arm(c); PanelPNG(c, dir, @"panel-live-dark.png", NSAppearanceNameDarkAqua); [c stop:nil];
}
int main(int n, char **v) {
    @autoreleasepool {
        gHeadless = YES; [NSApplication sharedApplication]; NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
        gScreens = TScreens; gFacts = TFacts; gEnv = TEnv; gSupport = TSupport; gLab = TLab; gSC = TSC; gAX = TAX; gAskSC = TAskSC; gAskAX = TAskAX;
        NSString *dir = n > 1 ? @(v[1]) : @"."; gGood = Img(VPW, VPH);
        geometry(dir); screens(); choices(); defaults(); flow(); live(dir); failures(); virtualDisplay(); status(dir); panel(dir);
        for (NSWindow *w in NSApp.windows) OK(!w.visible);
        printf("%s 成功 %d 失敗 %d\n", gFail ? "NG" : "OK", gPass, gFail);
    }
    return gFail ? 1 : 0;
}
