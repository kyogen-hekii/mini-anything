// Haas の音声入力の使用状況の表示。Hub / Link / 画面 / 使用状況はすべて代役で、実際のプロセスも音声デバイスも調べず、窓も出さない
#define MK_TESTING 1
#include "main.m"

static int gFail, gPass;
#define OK(c) do { if (c) gPass++; else { gFail++; fprintf(stderr, "NG %d: %s\n", __LINE__, #c); } } while (0)

// ---- 代役
static int gValue, gCalls, gOffMain; // 次に返す使用状況、呼ばれた回数、メインスレッド以外から呼ばれた回数
static int TInput(void) { gCalls++; gOffMain += !NSThread.isMainThread; return gValue; }
static NSArray<NSDictionary *> *gChoices; static void (^gFrame)(CGImageRef, NSString *); static void (^gKeys)(NSString *, int, int); static int gInputs;
@implementation MKHub
- (NSArray<NSDictionary *> *)choices { return gChoices; }
- (void)begin:(NSDictionary *)c screen:(NSScreen *)s frame:(void (^)(CGImageRef, NSString *))f error:(void (^)(NSString *))e { gFrame = f; }
- (BOOL)input:(NSString *)a x:(int)x y:(int)y { gInputs++; return NO; } // 必ず断る。Haas の操作なら応答は「拒否」になる
- (void)stop {}
@end
@implementation MKLink
- (BOOL)start:(void (^)(NSString *, int, int))h { gKeys = h; return YES; }
- (void)setRole:(int)r {}
- (void)stop {}
@end
@implementation VPDisplay
- (void)start:(void (^)(NSScreen *, NSError *))c { abort(); }
- (void)beginCaptureOfWindow:(NSWindow *)w frame:(void (^)(CGImageRef))f error:(void (^)(NSError *))e { abort(); }
- (void)stop { abort(); }
@end
@implementation VPDisplay (OneXFallback)
- (BOOL)allowsOneXFallback { return NO; }
- (void)setAllowsOneXFallback:(BOOL)b { abort(); }
- (BOOL)usingOneXFallback { return NO; }
- (NSString *)scaleLabel { return @""; }
- (void)prepareContentView:(NSView *)v {}
@end
@interface FakeScreen : NSObject @end
@implementation FakeScreen
- (NSDictionary *)deviceDescription { return @{@"NSScreenNumber": @4242}; }
- (NSRect)frame { return NSMakeRect(0, 0, 2560, 1440); }
- (CGFloat)backingScaleFactor { return 1; }
- (NSString *)localizedName { return @"Fake"; }
@end
static NSArray<NSScreen *> *TScreens(void) { static id s; if (!s) s = [FakeScreen new]; return @[s]; }
static MKFacts TFacts(NSScreen *s) { return (MKFacts){2560, 1440, 0, NO}; }
static NSString *Nothing(void) { return nil; }
static NSArray<NSNumber *> *NoLab(void) { return @[]; }
static BOOL Yes(void) { return YES; }
static void NoAsk(void) { abort(); }

// ---- 画素。期待値は合成側の定数を使わず、仕様の値を直接書く
static const uint32_t kNone = 0xFF0B0D10, kUnknown = 0xFF101010, kUsing = 0xFF00FFFF, kFree = 0xFFFFFFFF, kOff = 0xFFFF0000;
static BOOL InBlock(int x, int y) { return x >= 2352 && x < 2416 && y >= 1344 && y < 1392; }
static CGImageRef gGood, gShown; // 1440x1976 の映像、最後に出た出力
static NSData *Bytes(CGImageRef i) { return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(i))); }
// 右余白の下側 (y992以降) の全画素。版の目印、Haas の応答2枚 (h0, h1)、使用状況の1枚、それ以外は暗色
static BOOL Margin(uint32_t input, uint32_t h0, uint32_t h1) {
    if (!gShown || CGImageGetWidth(gShown) != 2560 || CGImageGetHeight(gShown) != 1440) return NO;
    const uint32_t b[7] = {0xFF00FFFF, 0xFFFFFF00, 0xFF00FFFF, kNone, h0, h1, input}; // y1056 から48ずつ
    NSData *d = Bytes(gShown); const uint32_t *p = d.bytes; size_t rb = CGImageGetBytesPerRow(gShown) / 4, bad = 0;
    for (int y = 992; y < 1440; y++) for (int x = 2268; x < 2560; x++) bad += p[y * rb + x] != (x >= 2352 && x < 2416 && y >= 1056 && y < 1392 ? b[(y - 1056) / 48] : kNone);
    return !bad;
}
static BOOL Shows(uint32_t input) { return Margin(input, kUnknown, kUnknown); }

static void image(void) { // 使用状況だけを変えると、変わるのは帯がある時のその1枚だけ
    for (int role = -1; role <= 4; role++) for (int v = -1; v <= 5; v++) {
        int beat = v & 1, mask = (role + v + 2) % 8, haas = (v + 1) * 5 % 16; BOOL flow = v % 3 == 0, on = role >= 1 && role <= 3 && v >= 0;
        CGImageRef a = VPComposeInput(gGood, NULL, role, beat, mask, flow, haas, v), o = VPComposeImage(gGood, NULL, role, beat, mask, flow, haas);
        NSData *da = Bytes(a), *dob = Bytes(o); const uint32_t *p = da.bytes, *q = dob.bytes; size_t bad = da.length != 2560 * 1440 * 4 || dob.length != da.length;
        const uint32_t want = v == 1 ? kUsing : v == 2 ? kFree : v == 3 ? kOff : kUnknown;
        if (!bad) for (int y = 0; y < 1440; y++) for (int x = 0; x < 2560; x++) { size_t k = (size_t)y * 2560 + x; bad += p[k] != (on && InBlock(x, y) ? want : q[k]); if (InBlock(x, y)) bad += q[k] != kNone; }
        OK(!bad); CGImageRelease(a); CGImageRelease(o);
    }
}

// ---- 動作の条件
static void Settle(MKSession *s) { // 合成中と待ちの1枚が無くなるまで
    NSDate *t = [NSDate dateWithTimeIntervalSinceNow:5];
    do [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]]; while (([[s valueForKey:@"_busy"] boolValue] || [[s valueForKey:@"_dirty"] boolValue]) && s.state != MKIdle && t.timeIntervalSinceNow > 0);
}
static void Beats(MKSession *s, int n) { while (n--) { [s heartbeat]; Settle(s); } }
static void Poll(MKSession *s) { int n = gCalls; for (int i = 0; i < 3 && gCalls == n; i++) Beats(s, 1); } // 次に読むまで
static MKRequest *Request(BOOL transport, BOOL control) {
    MKRequest *r = [MKRequest new]; r.choices = @{@1: gChoices[0], @2: gChoices[1]}; r.role = 1; r.source = r.output = 4242; r.transport = transport; r.control = control; return r;
}
static MKSession *Start(BOOL transport, BOOL control) {
    CGImageRelease(gShown); gShown = NULL; gFrame = nil; gKeys = nil; gCalls = gInputs = 0; gValue = 1;
    MKSession *s = [MKSession new]; s.openView = ^BOOL(MKRequest *r) { return YES; };
    s.onImage = ^(CGImageRef i) { CGImageRetain(i); CGImageRelease(gShown); gShown = i; };
    [s start:Request(transport, control)]; Settle(s); return s;
}
static void ArmUp(MKSession *s) { gFrame(gGood, @""); Settle(s); OK(!s.armed); Beats(s, 1); OK(s.armed); }

static void conditions(void) {
    MKSession *s = [MKSession new]; gCalls = 0; Beats(s, 4); OK(!gCalls); // 開始前
    s = Start(YES, YES); Beats(s, 4); OK(s.state == MKPreparing && !gCalls && Shows(kNone)); // 映像を待つ間は、読まず、出さない
    ArmUp(s); OK(!gCalls && Shows(kUnknown)); // 帯が出てから最初に読むまでは不明
    Beats(s, 12); OK(gCalls == 6 && !gOffMain && !gInputs); // 2回に1回、メインスレッドだけ。Hub へは何も送らない
    OK(Shows(kUsing));
    const int v[6] = {2, 3, 0, 1, 99, 2}; const uint32_t w[6] = {kFree, kOff, kUnknown, kUsing, kUnknown, kFree};
    for (int i = 0; i < 6; i++) { gValue = v[i]; Poll(s); OK(Shows(w[i])); }
    gValue = 1; int n = gCalls; gFrame(gGood, @""); Settle(s); OK(gCalls == n && Shows(kFree)); // 新しい映像だけでは読み直さない
    // Haas の応答とは独立。応答は使用状況を変えず、使用状況を読んでも応答は変わらない
    gKeys(@"padKey", 10, 1446); Settle(s); OK(gInputs == 1 && gCalls == n && Margin(kFree, 0xFFFFFFFF, 0xFFFFFF00));
    gValue = 3; Poll(s); OK(gInputs == 1 && Margin(kOff, 0xFFFFFFFF, 0xFFFFFF00));
    n = gCalls; gKeys(@"padBurst", 0x555, 1446); gKeys(@"padBurst", 0x100, 1446); Settle(s); OK(gInputs == 3 && gCalls == n && Margin(kOff, 0xFFFFFFFF, 0xFFFFFF00)); [s stop:@"x"]; // 断られた連打は、応答も使用状況も変えない

    // 受付の停止で消え、再開しても前の値は残らない
    s = Start(YES, YES); ArmUp(s); Poll(s); OK(Shows(kUsing)); [s setControl:NO]; Settle(s); n = gCalls; OK(Shows(kNone));
    Beats(s, 4); OK(gCalls == n && Shows(kNone)); [s setControl:YES]; Settle(s); OK(!s.armed && gCalls == n && Shows(kUnknown));
    Beats(s, 1); OK(s.armed && gCalls == n && Shows(kUnknown)); Poll(s); OK(gCalls == n + 1 && Shows(kUsing));
    // 切替も同じ
    n = gCalls; [s switchTo:2]; Settle(s); Beats(s, 4); OK(s.state == MKPreparing && gCalls == n && Shows(kNone)); ArmUp(s); OK(s.role == 2 && gCalls == n && Shows(kUnknown)); Poll(s); OK(Shows(kUsing));
    // 停止後は読まない。同じセッションで始め直しても不明から
    n = gCalls; [s stop:@"x"]; Beats(s, 4); OK(s.state == MKIdle && gCalls == n);
    [s start:Request(YES, YES)]; Settle(s); OK(Shows(kNone)); ArmUp(s); OK(gCalls == n && Shows(kUnknown)); [s stop:@"x"];

    s = Start(YES, NO); gFrame(gGood, @""); Settle(s); Beats(s, 6); OK(s.state == MKLive && !gCalls && Shows(kNone)); [s stop:@"x"]; // 表示だけの出力
    s = Start(NO, YES); gFrame(gGood, @""); Settle(s); Beats(s, 6); OK(s.state == MKLive && !gCalls && gShown == gGood); [s stop:@"x"]; // Mac内の確認
}
int main(void) {
    @autoreleasepool {
        gHeadless = YES; gEnv = gSupport = Nothing; gLab = NoLab; gScreens = TScreens; gFacts = TFacts; gSC = gAX = Yes; gAskSC = gAskAX = NoAsk; gInput = TInput;
        gChoices = @[@{@"role": @1, @"pid": @101, @"wid": @201}, @{@"role": @2, @"pid": @102, @"wid": @202}];
        CGContextRef c = CGBitmapContextCreate(NULL, 1440, 1976, 8, 0, VPSRGB(), kBGRA); CGContextSetRGBFillColor(c, 0.3, 0.6, 0.2, 1); CGContextFillRect(c, CGRectMake(0, 0, 1440, 1976)); gGood = CGBitmapContextCreateImage(c); CGContextRelease(c);
        image(); conditions();
        printf("音声入力の使用状況: %s 成功 %d 失敗 %d\n", gFail ? "NG" : "OK", gPass, gFail);
    }
    return gFail ? 1 : 0;
}
