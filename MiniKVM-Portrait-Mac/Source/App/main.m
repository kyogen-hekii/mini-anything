// MiniKVM Portrait 0.4.7 - 操作パネル、出力の合成、Hub / Link / 仮想画面の寿命管理
// 起動しただけでは何も取得・移動・登録しない。利用者が窓を選んで開始した間だけ動く。
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>
#import "../Engine/VPDisplayFallback.h"
#import "HaasInput.h"
#if __has_include("../Hub/Hub.h")
#import "../Hub/Hub.h"
#else
@interface MKHub : NSObject
- (NSArray<NSDictionary *> *)choices;
- (void)begin:(NSDictionary *)choice screen:(NSScreen *)screen frame:(void (^)(CGImageRef portrait, NSString *quality))frame error:(void (^)(NSString *message))error;
- (BOOL)input:(NSString *)action x:(int)x y:(int)y;
- (void)stop;
@end
#endif
#if __has_include("../Link/Link.h")
#import "../Link/Link.h"
#else
@interface MKLink : NSObject
- (BOOL)start:(void (^)(NSString *action, int x, int y))handler;
- (void)setRole:(int)role;
- (void)stop;
@property (nonatomic, readonly) NSUInteger downCount, packetCount;
@end
#endif
@protocol MKFlowLink <NSObject> // 短いスクロール (flow0〜flow15) に対応した Link だけが持つ。必ず respondsToSelector で確かめてから読む
@optional
@property (nonatomic, readonly) BOOL flowAvailable;
@end
@protocol MKHaasHub <NSObject> // Haas の結果を返せる Hub だけが持つ。必ず respondsToSelector で確かめてから渡す
@optional
@property (nonatomic, copy) void (^haasReply)(int code); // input が YES を返した padKey 10 / 11 ごとに、後から1回だけ。1 渡せた / 2 未起動 / 3 その他の拒否 / 4 起動失敗 / 5 窓が前面でないか動いた / 6 保護入力・ダイアログ・ロック / 7 処理中
@property (nonatomic, readonly) int lastHaasRefusal; // input が padKey 10 / 11 に NO を返した直後にだけ読む。5〜7 は上と同じ意味で、それ以外は 3 とみなす。haasReply だけを持つ Hub もある
@end

#pragma mark - 幾何と合成 (左上原点・物理ピクセル。Final/Release/main.m と同じ配置)
enum { VPW = 1440, VPH = 1976, VOW = 2560, VOH = 1440, VOX = 292, VMX = 96, VMY = 512, VMW = 64, VMH = 48, MKSX = 2352, MKCY = 800, MKVY = 1056, MKHY = 1248 };
static NSString *const kVersion = @"0.4.7"; // Info.plist と同じ値。上げる時は kVersionMark も必ず見直す
static const uint32_t kVersionMark[3] = {0xFF00FFFF, 0xFFFFFF00, 0xFFFF00FF}; // 0.4.7 だけの版の目印 (上から 水色 / 黄 / 紫。3枚目は 0.4.6 が水色、0.4.5 が黄、0.4.4 が白、0.4.3 が赤、0.4.2 が青、0.4.1 が緑)
_Static_assert(MKSX >= VOX + VPH && MKSX + VMW <= VOW && MKVY >= MKCY + 4 * VMH && MKHY >= MKVY + 3 * VMH && MKHY + 2 * VMH <= VOH, "版の目印と Haas の応答は右余白の空きに収める");
// 結果の値の順。まだ無し 黒 / 渡せた 緑 / 未起動 赤 / その他の拒否 黄 / 起動失敗 紫 / 窓が前面でないか動いた 水色 / 保護入力・ダイアログ・ロック 青 / 処理中 白
static const uint32_t kHaasColor[8] = {0xFF101010, 0xFF00FF00, 0xFFFF0000, 0xFFFFFF00, 0xFFFF00FF, 0xFF00FFFF, 0xFF0000FF, 0xFFFFFFFF};
enum { MKIY = MKHY + 2 * VMH }; // 1344。Haas の音声入力の使用状況は、応答のすぐ下の1枚
_Static_assert(MKIY == 1344 && MKIY + VMH <= VOH, "音声入力の使用状況は右余白の空きに収める");
static const uint32_t kInputColor[4] = {0xFF101010, 0xFF00FFFF, 0xFFFFFFFF, 0xFFFF0000}; // MKHaasInput の値の順。不明 黒 / 使用中 水色 / 未使用 白 / 未起動 赤
static const uint32_t kMargin = 0xFF0B0D10, kBlank = 0xFF1A1D22;
static const uint32_t kMarker[8] = {0xFF00FFFF, 0xFFFF00FF, 0xFFFFFF00, 0xFF00FF00, 0xFF0000FF, 0xFFFF0000, 0xFFFFFFFF, 0xFF00FFFF};
static const uint32_t kRoleColor[4] = {0, 0xFFFF0000, 0xFF00FF00, 0xFF0000FF}; // Rex 赤, Web 緑, Claude 青
static NSString *const kRoleName[4] = {@"", @"Rex", @"Chrome", @"Claude"};
static BOOL gHeadless = NO; // テスト時は窓を一切表示しない

static inline CGPoint VPToOut(CGPoint uv) { return CGPointMake(VOX + VPH - 1 - uv.y, uv.x); }
__unused static inline CGPoint VPToPortrait(CGPoint xy) { return CGPointMake(xy.y, VOX + VPH - 1 - xy.x); }

static void MKBlock(uint32_t *dst, int x0, int y0, uint32_t c) {
    for (int y = 0; y < VMH; y++) for (int x = 0; x < VMW; x++) dst[(size_t)(y0 + y) * VOW + x0 + x] = c;
}
// 縦画像(BGRA)を右90度回転し x=292..2267 へ等倍配置。role が 1..3 の時だけ右の帯と、その下の対応表示を描く。
// 対応表示は上から 黄 / 登録済みの役割 (mask の bit0 Rex=赤, bit1 Chrome=緑, bit2 Claude=青) / 短いスクロール (可=水色, 不可=赤紫) / 黄。
// 版の目印は役割・鼓動・登録・短いスクロールに関係なく、出力には必ず描く。以前の帯と対応表示の位置と色は変えない。
// Haas の応答も必ず描く。切替中に消すと、iPad には白から黒への反転 (新しい応答) に見えてしまう。
// haas = 結果 (0〜7) * 2 + 反転 (0 黒, 1 白)。0 が初期の黒 / 黒。
static void VPCompose(const uint32_t *src, uint32_t *dst, int role, int beat, int mask, BOOL flow, int haas) {
    for (size_t i = 0; i < (size_t)VOW * VOH; i++) dst[i] = kMargin;
    for (int b = 0; b < 8; b++) MKBlock(dst, VMX, VMY + b * VMH, kMarker[b]);
    for (int b = 0; b < 3; b++) MKBlock(dst, MKSX, MKVY + b * VMH, kVersionMark[b]);
    MKBlock(dst, MKSX, MKHY, haas & 1 ? 0xFFFFFFFF : 0xFF101010);
    MKBlock(dst, MKSX, MKHY + VMH, kHaasColor[haas >= 0 && haas < 16 ? haas / 2 : 0]);
    if (role >= 1 && role <= 3) {
        const uint32_t s[5] = {0xFFFF00FF, 0xFF00FFFF, kRoleColor[role], beat & 1 ? 0xFF101010 : 0xFFFFFFFF, 0xFF00FFFF};
        for (int b = 0; b < 5; b++) MKBlock(dst, MKSX, VMY + b * VMH, s[b]);
        const uint32_t roles = 0xFF000000 | (mask & 1 ? 0xFF0000 : 0) | (mask & 2 ? 0x00FF00 : 0) | (mask & 4 ? 0x0000FF : 0);
        const uint32_t e[4] = {0xFFFFFF00, roles, flow ? 0xFF00FFFF : 0xFFFF00FF, 0xFFFFFF00};
        for (int b = 0; b < 4; b++) MKBlock(dst, MKSX, MKCY + b * VMH, e[b]);
    }
    const int B = 32;
    for (int ub = 0; ub < VPW; ub += B)
        for (int vb = 0; vb < VPH; vb += B)
            for (int u = ub; u < MIN(ub + B, VPW); u++) {
                CGPoint top = VPToOut(CGPointMake(u, 0));
                uint32_t *row = dst + (size_t)top.y * VOW + (size_t)top.x;
                for (int v = vb; v < MIN(vb + B, VPH); v++) row[-v] = src ? (src[(size_t)v * VPW + u] | 0xFF000000) : kBlank;
            }
}
static void VPFree(void *info, const void *data, size_t size) { free((void *)data); }
static const CGBitmapInfo kBGRA = (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little;
static CGColorSpaceRef VPSRGB(void) {
    static CGColorSpaceRef s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
    return s;
}
// input = Haas の音声入力の使用状況 (MKHaasInput の値)。帯と同じく role が 1..3 の時だけ描く。負なら描かず、知らない値は不明とする。
static CGImageRef VPComposeInput(CGImageRef img, CGColorSpaceRef outSpace, int role, int beat, int mask, BOOL flow, int haas, int input) CF_RETURNS_RETAINED {
    uint32_t *src = NULL, *dst = malloc((size_t)VOW * VOH * 4);
    if (!dst) return NULL;
    if (img) {
        // 元画像の色空間のまま写し、色変換も補間も起こさない
        CGColorSpaceRef cs = CGImageGetColorSpace(img);
        if (!cs || CGColorSpaceGetModel(cs) != kCGColorSpaceModelRGB || !CGColorSpaceSupportsOutput(cs)) cs = VPSRGB();
        src = calloc((size_t)VPW * VPH, 4);
        CGContextRef c = src ? CGBitmapContextCreate(src, VPW, VPH, 8, VPW * 4, cs, kBGRA) : NULL;
        if (!c) { free(src); free(dst); return NULL; }
        CGContextSetInterpolationQuality(c, kCGInterpolationNone);
        CGContextSetBlendMode(c, kCGBlendModeCopy);
        CGContextDrawImage(c, CGRectMake(0, 0, VPW, VPH), img);
        CGContextRelease(c);
    }
    VPCompose(src, dst, role, beat, mask, flow, haas); free(src);
    if (role >= 1 && role <= 3 && input >= 0) MKBlock(dst, MKSX, MKIY, kInputColor[input <= 3 ? input : 0]);
    CGDataProviderRef p = CGDataProviderCreateWithData(NULL, dst, (size_t)VOW * VOH * 4, VPFree);
    CGImageRef r = CGImageCreate(VOW, VOH, 8, 32, VOW * 4, outSpace ?: VPSRGB(), kBGRA, p, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(p);
    return r;
}
static CGImageRef VPComposeImage(CGImageRef img, CGColorSpaceRef outSpace, int role, int beat, int mask, BOOL flow, int haas) CF_RETURNS_RETAINED { // 音声入力の使用状況を描かない
    return VPComposeInput(img, outSpace, role, beat, mask, flow, haas, -1);
}

#pragma mark - 画面・許可・安全確認 (読み取りだけ。gXxx はテストで差し替える)
typedef struct { size_t pw, ph; double rotation; BOOL lab; } MKFacts;
static CGDirectDisplayID MKID(NSScreen *s) { return [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; }
static BOOL VPIsLabDisplay(CGDirectDisplayID d) { // どのビルドが作ったものでも、この試作の仮想画面なら YES
    if (CGDisplayVendorNumber(d) == 0x5650 && CGDisplayModelNumber(d) == 0x4C31) return YES;
    for (NSScreen *s in NSScreen.screens) if (MKID(s) == d && [s.localizedName hasPrefix:@"MiniKVM Portrait Lab"]) return YES;
    return NO;
}
static NSArray<NSNumber *> *VPLabDisplays(void) {
    CGDirectDisplayID ids[32]; uint32_t n = 0; NSMutableArray *a = [NSMutableArray new];
    if (CGGetOnlineDisplayList(32, ids, &n) == kCGErrorSuccess) for (uint32_t i = 0; i < n; i++) if (VPIsLabDisplay(ids[i])) [a addObject:@(ids[i])];
    return a;
}
static NSArray<NSScreen *> *MKRealScreens(void) { return NSScreen.screens; }
static MKFacts MKRealFacts(NSScreen *s) {
    CGDirectDisplayID d = MKID(s); MKFacts f = {0, 0, CGDisplayRotation(d), VPIsLabDisplay(d)};
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(d);
    if (m) { f.pw = CGDisplayModeGetPixelWidth(m); f.ph = CGDisplayModeGetPixelHeight(m); CGDisplayModeRelease(m); }
    return f;
}
// 開始・継続してはいけない理由。問題なければ nil。確認できない項目は「不可」とみなす。
static NSString *VPEnvProblem(NSDictionary *session, BOOL primaryAwake, BOOL primaryIsLab) {
    if (!session) return @"操作中のログイン画面を確認できません。";
    BOOL (^yes)(NSString *) = ^BOOL(NSString *k) { return [session[k] isKindOfClass:NSNumber.class] && [session[k] boolValue]; };
    id lock = session[@"CGSSessionScreenIsLocked"]; // 非公開キー。値があって NO 以外ならロックとみなす
    if (lock && !([lock isKindOfClass:NSNumber.class] && ![lock boolValue])) return @"画面がロックされています。";
    if (!yes((__bridge NSString *)kCGSessionOnConsoleKey) || !yes((__bridge NSString *)kCGSessionLoginDoneKey)) return @"このユーザの画面が操作中ではありません。";
    if (primaryIsLab) return @"仮想画面が主画面になっています。";
    if (!primaryAwake) return @"点灯している主画面がありません。";
    return nil;
}
static NSString *VPEnvBlocker(void) {
    CGDirectDisplayID m = CGMainDisplayID(); BOOL shown = NO;
    for (NSScreen *s in NSScreen.screens) shown |= MKID(s) == m;
    BOOL awake = m != kCGNullDirectDisplay && shown && CGDisplayIsOnline(m) && CGDisplayIsActive(m) && !CGDisplayIsAsleep(m);
    return VPEnvProblem(CFBridgingRelease(CGSessionCopyCurrentDictionary()), awake, VPIsLabDisplay(m));
}
static NSString *VPSupportBlocker(void) { return NSClassFromString(@"CGVirtualDisplay") ? nil : @"このmacOSには仮想画面の機能がありません。"; }
static BOOL MKRealSC(void) { return CGPreflightScreenCaptureAccess(); }
static BOOL MKRealAX(void) { return AXIsProcessTrusted(); }
static void MKAskSC(void) { CGRequestScreenCaptureAccess(); }
static void MKAskAX(void) { AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES}); }

static NSString *(*gEnv)(void) = VPEnvBlocker, *(*gSupport)(void) = VPSupportBlocker;
static NSArray<NSNumber *> *(*gLab)(void) = VPLabDisplays;
static NSArray<NSScreen *> *(*gScreens)(void) = MKRealScreens;
static MKFacts (*gFacts)(NSScreen *) = MKRealFacts;
static BOOL (*gSC)(void) = MKRealSC, (*gAX)(void) = MKRealAX;       // 確認だけ。ダイアログは出さない
static void (*gAskSC)(void) = MKAskSC, (*gAskAX)(void) = MKAskAX;   // 「許可する」を押した時だけ呼ぶ
static int (*gInput)(void) = MKHaasInput;                           // メインスレッドから、操作を受け付けている間だけ呼ぶ

// 画面の使える範囲に全体が収まっていれば動かさない。はみ出すか別の画面なら中央へ。入りきらない時は題名と左端を優先する
static NSPoint MKPanelOrigin(NSRect w, NSRect vis) {
    if (NSContainsRect(vis, w)) return w.origin;
    return NSMakePoint(round(NSMinX(vis) + MAX(0, NSWidth(vis) - NSWidth(w)) / 2), round(NSMaxY(vis) - NSHeight(w) - MAX(0, NSHeight(vis) - NSHeight(w)) / 2));
}
// 操作パネルを画面 s の見える所へ出すだけ。キーウィンドウにもアプリの切替にもせず、入力中のアプリから文字を奪わない
static void MKRaise(NSWindow *w, NSScreen *s) {
    if (gHeadless) return;
    if (NSApp.hidden) [NSApp unhideWithoutActivation];
    if (w.visible && !w.onActiveSpace) [w orderOut:nil]; // 別の操作スペースにある時は、今のスペースへ出し直す
    [w setFrameOrigin:MKPanelOrigin(w.frame, s.visibleFrame)];
    [w orderFrontRegardless];
}
static void (*gRaise)(NSWindow *, NSScreen *) = MKRaise;

static NSString *VPLiveBlocker(void) {
    NSString *b = gSupport() ?: gEnv(); if (b) return b;
    NSArray *left = gLab();
    return left.count ? [NSString stringWithFormat:@"以前の仮想画面（ID %@）が残っています。", [left componentsJoinedByString:@", "]] : nil;
}
static NSScreen *MKScreen(CGDirectDisplayID d) {
    if (d) for (NSScreen *s in gScreens()) if (MKID(s) == d) return s;
    return nil;
}
static BOOL MKQualifies(NSScreen *s) { // 2560x1440 の等倍で、仮想画面ではない
    if (!s) return NO;
    MKFacts f = gFacts(s);
    return !f.lab && f.pw == VOW && f.ph == VOH && f.rotation == 0 && s.backingScaleFactor == 1 && s.frame.size.width == VOW && s.frame.size.height == VOH;
}
static NSScreen *MKSoleOutput(void) { // 候補がちょうど1台の時だけ自動で選ぶ
    NSScreen *hit = nil;
    for (NSScreen *s in gScreens()) if (MKQualifies(s)) { if (hit) return nil; hit = s; }
    return hit;
}
static NSScreen *MKAutoSource(CGDirectDisplayID output) { // Retina、出力以外の画面、出力の裏、の順
    NSScreen *other = nil, *same = nil;
    for (NSScreen *s in gScreens()) {
        if (gFacts(s).lab) continue;
        if (MKID(s) == output) { same = s; continue; }
        if (s.backingScaleFactor >= 2) return s;
        if (!other) other = s;
    }
    return other ?: same;
}
static BOOL MKSame(NSDictionary *a, NSDictionary *b) { // 窓の同一性は役割・プロセス・窓番号と、あればアプリの識別子で決める
    for (NSString *k in @[@"bundle", @"bundleID"]) if (a[k] != b[k] && ![a[k] isEqual:b[k]]) return NO;
    return a && b && [a[@"role"] isEqual:b[@"role"]] && [a[@"pid"] isEqual:b[@"pid"]] && [a[@"wid"] isEqual:b[@"wid"]];
}
// "text:" の後が1〜96文字 (Unicodeスカラ) で、制御文字・改行・壊れたサロゲートが無く、x=y=0 の時だけ YES。
static BOOL MKTextOK(NSString *a, int x, int y) {
    NSUInteger n = a.length, count = 0;
    if (x || y || n <= 5 || n > 5 + 96 * 2 || ![a hasPrefix:@"text:"]) return NO;
    for (NSUInteger i = 5; i < n; i++, count++) {
        unichar c = [a characterAtIndex:i];
        if (c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0x2028 || c == 0x2029 || CFStringIsSurrogateLowCharacter(c)) return NO;
        if (CFStringIsSurrogateHighCharacter(c) && (++i >= n || !CFStringIsSurrogateLowCharacter([a characterAtIndex:i]))) return NO;
    }
    return count <= 96;
}

// Hub へ渡してよい位置付きの操作。名前が完全に一致した時だけ YES (flow0〜flow15 と横の hflow0〜hflow15 は 0 埋めなしの十進)
static BOOL MKPointAction(NSString *a) {
    static NSSet *all; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSMutableSet *s = [NSMutableSet setWithArray:@[@"tap", @"right", @"up", @"down", @"fastUp", @"fastDown"]];
        for (int i = 0; i < 16; i++) { [s addObject:[NSString stringWithFormat:@"flow%d", i]]; [s addObject:[NSString stringWithFormat:@"hflow%d", i]]; }
        all = [s copy];
    });
    return a && [all containsObject:a];
}
// iPadのキー。x = 1 左 2 下 3 上 4 右 5 Backspace 6 ForwardDelete 7 Return 8 Esc 9 Tab 10 Haas切替 11 Haas取消
// 12 ⌘C 13 ⌘V 14 ⌘X 15 ⌘A 16 ⌘Z 17 ⌘⇧- (拡大) 18 ⌘- (縮小)。y は位置ではなく、決まった値 (1446) だけ
enum { MKPadHaas = 10, MKPadHaasCancel = 11, MKPadLast = 18, MKPadY = 0x5A6 };
static BOOL MKPadAction(NSString *a, int x, int y) { return [a isEqual:@"padKey"] && x >= 1 && x <= MKPadLast && y == MKPadY; }
// 矢印と Backspace / ForwardDelete (padKey の 1〜6) を1〜3打まとめたもの。x = 1打目 << 8 | 2打目 << 4 | 3打目 で、0 は末尾の省略だけ。y は padKey と同じ決まった値。
// 途中の穴、1〜6 以外、余分なビットは通さない。分けずに1つの操作のまま Hub へ渡す。Haas の操作は決して含まない
static BOOL MKBurstAction(NSString *a, int x, int y) {
    if (![a isEqual:@"padBurst"] || y != MKPadY || x < 0x100 || x > 0x666) return NO;
    const int second = x >> 4 & 15, third = x & 15; // 1打目は上の範囲で 1〜6 に決まる
    return second <= 6 && third <= 6 && (second || !third);
}

// Hub が最後のスクロールの要約を出せる時だけ読む (任意の - (NSString *)scrollStatus)。余白に収まる長さの1行へ整える。
static NSString *MKScrollText(id hub) {
    if (hub && ![hub respondsToSelector:@selector(scrollStatus)]) return @"情報なし";
    id v = [hub performSelector:@selector(scrollStatus)]; NSMutableArray *w = [NSMutableArray new];
    if ([v isKindOfClass:NSString.class]) for (NSString *p in [v componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) if (p.length) [w addObject:p];
    NSString *s = [w componentsJoinedByString:@" "]; if (!s.length) return @"まだありません";
    return s.length <= 48 ? s : [[s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:47].location] stringByAppendingString:@"…"];
}

static NSString *MKClock(double sec) { int s = (int)ceil(MAX(0, sec)); return [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60]; } // 時:分:秒
static NSString *MKSpan(double sec) { int m = (int)(sec / 60); return m % 60 ? [NSString stringWithFormat:@"%d分", m] : [NSString stringWithFormat:@"%d時間", m / 60]; }

#pragma mark - セッション (開始・切替・監視・停止)
typedef NS_ENUM(NSInteger, MKState) { MKIdle, MKPreparing, MKLive };
@interface MKRequest : NSObject
@property (nonatomic, copy) NSDictionary<NSNumber *, NSDictionary *> *choices; // 役割 -> Hub が返した選択肢そのもの
@property (nonatomic) int role;
@property (nonatomic) CGDirectDisplayID source, output; // output は出力時だけ使う
@property (nonatomic) BOOL transport, useVirtual, control;
@end
@implementation MKRequest @end

@interface MKSession : NSObject
@property (nonatomic, readonly) MKState state;
@property (nonatomic, readonly) MKRequest *request;
@property (nonatomic, readonly) int role;
@property (nonatomic, readonly) NSString *message, *quality, *residue, *scaleText;
@property (nonatomic, readonly) double remaining;
@property (nonatomic, readonly) BOOL controlOn, armed, cleaning;
@property (nonatomic, readonly) NSUInteger downCount, packetCount; // 今の受付で届いたキーと有効な命令の数。中身は持たない
@property (nonatomic, readonly) NSString *scrollText;
@property (nonatomic) double limit, residueDelay, haasHold;
@property (nonatomic) NSColorSpace *outSpace;
@property (nonatomic, copy) BOOL (^openView)(MKRequest *);
@property (nonatomic, copy) void (^closeView)(void);
@property (nonatomic, copy) void (^screensMoved)(void);
@property (nonatomic, copy) void (^onImage)(CGImageRef);
@property (nonatomic, copy) void (^onChange)(void);
@property (nonatomic, copy) void (^onReturn)(MKRequest *); // iPadからの停止か時間切れで、出力を片付け終えた時だけ。始め直しはしない
@end
static void MKMain(void (^b)(void)) { if (NSThread.isMainThread) b(); else dispatch_async(dispatch_get_main_queue(), b); }

@implementation MKSession {
    MKHub *_hub, *_lister; MKLink *_link; VPDisplay *_engine; CGDirectDisplayID _virtualID;
    NSUInteger _gen, _watch; dispatch_queue_t _q; CGImageRef _last; BOOL _busy, _dirty;
    int _haas, _haasDue, _haasOld; // 今の応答の表示 (VPCompose と同じ値)、結果待ちの数、受付を閉じる前から待っていて表示しない数
    NSMutableArray<NSNumber *> *_haasShow; // 見せている結果と、その後に見せる結果
    int _input; // Haas の音声入力の使用状況 (MKHaasInput の値)。受付を閉じたら 0 不明へ戻す
    int _beat, _firstBeat; double _deadline, _tHub; NSTimer *_second, *_pulse; id _activity; NSString *_linkNote;
}
- (instancetype)init {
    if ((self = [super init])) {
        _limit = 14400; _residueDelay = 3; _firstBeat = -1; _lister = [MKHub new];
        _haasHold = 0.4; // 鼓動と同じ間隔
        _q = dispatch_queue_create("mk.render", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    }
    return self;
}
- (void)changed { if (_onChange) _onChange(); }
- (NSArray<NSDictionary *> *)choices { return gSC() && gAX() ? [_lister choices] ?: @[] : @[]; }
// 選んだ窓がまだ同じものとして存在するか。無ければ理由を返し、別の窓へは決して切り替えない。
- (NSString *)choiceProblem:(MKRequest *)r role:(int)role {
    BOOL ok = role >= 1 && role <= 3; NSDictionary *c = ok ? r.choices[@(role)] : nil;
    if (!c) return [NSString stringWithFormat:@"%@のウィンドウが選ばれていません。", ok ? kRoleName[role] : @"表示する役割"];
    for (NSDictionary *d in [self choices]) if (MKSame(c, d)) return nil;
    return [NSString stringWithFormat:@"選んだ%@のウィンドウが見つかりません。選び直してください。", kRoleName[role]];
}
- (NSString *)problem:(MKRequest *)r {
    if (!gSC() || !gAX()) return @"先に画面収録とアクセシビリティを許可してください。";
    NSString *p = r.useVirtual ? VPLiveBlocker() : gEnv(); if (p) return p;
    if (r.useVirtual && _cleaning) return @"前回の仮想画面を片付けています。";
    if (r.transport && !MKQualifies(MKScreen(r.output))) return @"iPadへの出力に、等倍の2560×1440の画面を選んでください。";
    NSScreen *s = MKScreen(r.source);
    if (!r.useVirtual && (!s || gFacts(s).lab)) return @"ウィンドウを置く画面を選んでください。";
    return [self choiceProblem:r role:r.role];
}
- (void)start:(MKRequest *)r {
    if (_state != MKIdle) return;
    NSString *p = [self problem:r];
    if (p) { _message = p; [self changed]; return; }
    _request = r; _role = r.role; _state = MKPreparing; _quality = nil; _beat = _haas = 0; _firstBeat = -1; _armed = NO; _linkNote = nil;
    _tHub = CACurrentMediaTime(); _deadline = _tHub + _limit; _remaining = _limit;
    NSUInteger g = ++_gen; __weak typeof(self) w = self;
    if (!gHeadless) {
        // 出力中だけ、時間切れまでの間、画面の自動消灯を待たせる
        _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated | (r.transport ? NSActivityIdleDisplaySleepDisabled : 0) reason:@"iPadへの表示"];
        _second = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [w second:CACurrentMediaTime()]; }];
        _pulse = [NSTimer timerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) { [w heartbeat]; }];
        for (NSTimer *t in @[_second, _pulse]) [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
    }
    if (!r.useVirtual) { [self openAndBegin]; return; }
    _message = @"仮想画面を準備しています…"; _watch++; _residue = nil;
    _engine = [VPDisplay new]; _engine.allowsOneXFallback = YES;
    [self changed];
    [_engine start:^(NSScreen *s, NSError *e) {
        MKSession *S = w; if (!S || S->_gen != g || S->_virtualID) return;
        if (!s || e) { [S fail:e.localizedDescription ?: @"仮想画面を作成できませんでした。"]; return; }
        NSString *env = gEnv(); if (env) { [S fail:env]; return; }
        double k = S->_engine.usingOneXFallback ? 1 : 2; // 1倍を認めるのはエンジンが代替表示と申告した時だけ
        if (!CGSizeEqualToSize(s.frame.size, CGSizeMake(VPW / k, VPH / k)) || s.backingScaleFactor != k) {
            [S fail:[NSString stringWithFormat:@"仮想画面が想定と違います（%.0f×%.0f @%.0fx）。", s.frame.size.width, s.frame.size.height, s.backingScaleFactor]]; return;
        }
        S->_virtualID = MKID(s); S->_scaleText = S->_engine.scaleLabel;
        [S openAndBegin];
    }];
}
- (void)openAndBegin {
    if (_request.transport && !MKQualifies(MKScreen(_request.output))) { [self fail:@"出力先の画面が使えなくなりました。"]; return; }
    if (!_openView || !_openView(_request)) { [self fail:@"表示用のウィンドウを開けませんでした。"]; return; }
    if (_request.transport && _request.control) [self openLink];
    [self beginHub];
}
- (void)beginHub {
    NSScreen *s = MKScreen(_request.useVirtual ? _virtualID : _request.source);
    if (!s) { [self fail:@"ウィンドウを置く画面が見つかりません。"]; return; }
    NSUInteger g = ++_gen; __weak typeof(self) w = self;
    _state = MKPreparing; _tHub = CACurrentMediaTime(); _quality = nil;
    _message = [NSString stringWithFormat:@"%@の映像を待っています…", kRoleName[_role]];
    [self queue]; [self changed];
    _hub = [MKHub new]; _haasDue = _haasOld = 0;
    id<MKHaasHub> h = (id<MKHaasHub>)_hub; // 必ず後から処理する。input の途中で呼ばれても、YES を受け取った後になる
    if ([h respondsToSelector:@selector(setHaasReply:)]) h.haasReply = ^(int code) { dispatch_async(dispatch_get_main_queue(), ^{ MKSession *S = w; if (S && S->_gen == g) [S haasDone:code]; }); };
    [_hub begin:_request.choices[@(_role)] screen:s frame:^(CGImageRef i, NSString *q) {
        CGImageRetain(i); MKMain(^{ MKSession *S = w; if (S && S->_gen == g) [S accept:i quality:q]; CGImageRelease(i); });
    } error:^(NSString *m) {
        MKMain(^{ MKSession *S = w; if (S && S->_gen == g) [S fail:m ?: @"ウィンドウを表示できませんでした。"]; });
    }];
}
- (void)accept:(CGImageRef)i quality:(NSString *)q {
    if (_state == MKIdle || !i) return;
    if (CGImageGetWidth(i) != VPW || CGImageGetHeight(i) != VPH) {
        [self fail:[NSString stringWithFormat:@"映像の大きさが想定と違います（%zu×%zu）。", CGImageGetWidth(i), CGImageGetHeight(i)]]; return;
    }
    CGImageRetain(i); CGImageRelease(_last); _last = i;
    BOOL news = _state != MKLive || !(q == _quality || [q isEqual:_quality]); _quality = [q copy];
    if (_state != MKLive) { _state = MKLive; _message = [self liveText]; }
    [self queue]; if (news) [self changed];
}
- (NSString *)liveText {
    if (!_request.transport) return [NSString stringWithFormat:@"%@をこのMacで確認しています。表示だけで、操作は届きません。", kRoleName[_role]];
    return [NSString stringWithFormat:@"%@を出力しています。%@", kRoleName[_role], _linkNote ?: _link ? @"iPadから操作できます。" : @"iPadからの操作は止めています。"];
}
#pragma mark 合成と鼓動
- (int)stripRole { return _link && _state == MKLive && _last ? _role : 0; } // 帯を出してよい時だけ役割を返す
- (int)stripMask { int m = 0; for (int r = 1; r <= 3; r++) if (_request.choices[@(r)]) m |= 1 << (r - 1); return m; } // 開始時に登録した役割
- (BOOL)stripFlow { id<MKFlowLink> l = (id<MKFlowLink>)_link; return [l respondsToSelector:@selector(flowAvailable)] && l.flowAvailable; }
- (void)heartbeat { // 0.4秒ごと。操作を受け付けている間は、2回に1回 Haas の音声入力の使用状況も読む
    _beat ^= 1; if (!self.stripRole) return;
    if (_armed && !_beat) _input = gInput();
    [self queue];
}
- (void)queue { _dirty = YES; [self pump]; }
- (void)pump { // 最新の1枚だけを処理し、遅れた分は捨てる
    if (!_dirty || _busy || _state == MKIdle) return;
    _dirty = NO;
    if (!_request.transport) { if (_onImage) _onImage(_last); return; }
    _busy = YES; NSUInteger g = _gen; NSColorSpace *cs = _outSpace; int role = self.stripRole, beat = _beat, mask = self.stripMask, haas = _haas, input = _input; BOOL flow = self.stripFlow;
    CGImageRef i = CGImageRetain(_last);
    dispatch_async(_q, ^{
        CGImageRef r = VPComposeInput(i, cs.CGColorSpace, role, beat, mask, flow, haas, input); CGImageRelease(i);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (g == self->_gen && self->_state != MKIdle) {
                if (!r) [self fail:@"出力画像を作れませんでした。"];
                else if (role != self.stripRole) self->_dirty = YES; // 途中で切り替わった古い1枚は出さない
                else { if (self->_onImage) self->_onImage(r); [self shown:role beat:beat]; }
            }
            CGImageRelease(r); [self pump];
        });
    });
}
- (void)shown:(int)role beat:(int)beat { // 帯が出て、鼓動が一度変わったのを確かめてから操作を受け付ける
    if (!role || _armed) return;
    if (_firstBeat < 0) { _firstBeat = beat; return; }
    if (beat != _firstBeat) { _armed = YES; [_link setRole:role]; [self changed]; }
}
#pragma mark iPadからの操作
- (BOOL)controlOn { return _link != nil; }
- (NSUInteger)downCount { return _link.downCount; }
- (NSUInteger)packetCount { return _link.packetCount; }
- (NSString *)scrollText { return MKScrollText(_hub); }
- (void)disarm { _armed = NO; _firstBeat = -1; _input = 0; [_link setRole:0]; _haasOld += _haasDue; _haasDue = 0; _haasShow = [NSMutableArray new]; }
- (void)openLink {
    if (_link) return;
    MKLink *l = [MKLink new]; __weak typeof(self) w = self; __weak MKLink *wl = l;
    if ([l start:^(NSString *a, int x, int y) { MKSession *S = w; MKLink *L = wl; if (S && L && S->_link == L) [S handle:a x:x y:y]; }]) { _link = l; _linkNote = nil; [self disarm]; }
    else { [l stop]; _linkNote = @"操作の受付を始められず、表示だけです。"; }
}
- (void)closeLink { MKLink *l = _link; [self disarm]; _link = nil; [l stop]; }
- (void)setControl:(BOOL)on {
    if (_state == MKIdle || !_request.transport || on == self.controlOn) return;
    _linkNote = nil; if (on) [self openLink]; else [self closeLink];
    if (_state == MKLive) _message = [self liveText];
    [self queue]; [self changed];
}
- (void)handle:(NSString *)a x:(int)x y:(int)y {
    NSUInteger g = _gen; __weak typeof(self) w = self;
    // 停止と切替は Link 自身の処理が終わってから行う
    if ([a isEqual:@"stop"]) { dispatch_async(dispatch_get_main_queue(), ^{ MKSession *S = w; if (S && S->_link) [S stop:@"iPadから停止しました。" back:YES]; }); return; }
    if (_state != MKLive || !_armed) return;
    NSUInteger r = [@[@"rex", @"web", @"claude"] indexOfObject:a];
    if (r != NSNotFound) { dispatch_async(dispatch_get_main_queue(), ^{ MKSession *S = w; if (S && S->_gen == g && S->_armed) [S switchTo:(int)r + 1]; }); return; }
    BOOL text = MKTextOK(a, x, y), key = MKPadAction(a, x, y), pad = key || MKBurstAction(a, x, y); // 本文は Hub へ渡すだけで、保存も記録も表示もしない
    if (!text && !pad && (!MKPointAction(a) || x < 0 || y < 0 || x >= VPW || y >= VPH)) return;
    BOOL done = [_hub input:a x:x y:y]; if (_state != MKLive) return;
    if (key && (x == MKPadHaas || x == MKPadHaasCancel)) { if (!done) { [self showHaas:[self haasRefusal]]; return; } _haasDue++; } // 断られたらHubからの結果は来ないので、ここで理由を出す
    NSString *m = done ? [self liveText] : text ? @"文字を入力できませんでした。入力欄を選んでから送り直してください。" : pad ? @"キーを送れませんでした。表示中のウィンドウを前面にしてから押し直してください。" : @"その位置は操作できないため、何もしませんでした。";
    if (![m isEqual:_message]) { _message = m; [self changed]; }
}
- (int)haasRefusal { // 断られた直後に読む。理由を持たない古い Hub と、5〜7 以外の値は「その他」の 3
    id<MKHaasHub> h = (id<MKHaasHub>)_hub; int why = [h respondsToSelector:@selector(lastHaasRefusal)] ? h.lastHaasRefusal : 3;
    return why >= 5 && why <= 7 ? why : 3;
}
- (void)haasDone:(int)code { // 結果は受け付けた順に1つずつ。待っていない結果と知らない値は出さない
    if (_haasOld) { _haasOld--; return; }
    if (!_haasDue) return;
    _haasDue--; if (code >= 1 && code <= 7) [self showHaas:code];
}
// 応答は1つずつ、haasHold 秒は見せる。続けて2回反転すると元の色へ戻り、iPad には応答が無かったように見えるため。
// (Hub は、待っている切替がある時に取消が来ると、取消を断り、同時に切替へも拒否を返す)
- (void)showHaas:(int)code { [_haasShow addObject:@(code)]; if (_haasShow.count == 1) [self turnHaas]; } // 先頭が今見せているもの
- (void)turnHaas { // 応答ごとに白黒を反転し、続けて同じ結果でも iPad が見分けられるようにする
    NSString *const say[8] = {nil, @"Haasへ操作を渡しました。録音できたかは、Haasの表示で確かめてください。", @"Haasが起動していません。このMacで起動してから、もう一度押してください。",
        @"Haasを操作できませんでした。少し待ち、表示中のウィンドウを前面にしてから押し直してください。", @"Haasへの操作を始められませんでした。このMacでHaasを確かめてください。",
        @"Haasを操作しませんでした。表示中のウィンドウが前面にないか、動いています。前面に戻して押し直してください。",
        @"Haasを操作しませんでした。保護入力、ダイアログ、画面ロックのいずれかです。解除して押し直してください。",
        @"Haasは前の操作を処理中です。続けて押さず、少し待ってから押し直してください。"};
    int code = _haasShow[0].intValue; NSMutableArray *mine = _haasShow; __weak typeof(self) w = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_haasHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MKSession *S = w; if (!S || S->_haasShow != mine) return; // 受付を閉じたか切り替えた後
        [mine removeObjectAtIndex:0]; if (mine.count) [S turnHaas];
    });
    _haas = code * 2 + !(_haas & 1); _message = say[code]; [self queue]; [self changed];
}
- (void)switchTo:(int)r {
    if (_state != MKLive || r == _role) return;
    NSString *p = [self choiceProblem:_request role:r]; // 切り替えられないなら今の表示を続ける
    if (p) { _message = p; [self changed]; return; }
    [self disarm]; _gen++; _state = MKPreparing; [self closeHub];
    if (_state != MKPreparing) return;
    _role = r; [self beginHub];
}
- (BOOL)closeHub { // 動かした窓を元へ戻す。途中で失敗したら NO
    MKHub *h = _hub; _hub = nil; CGImageRelease(_last); _last = NULL;
    @try { [h stop]; } @catch (NSException *e) { NSLog(@"[MiniKVMPortrait] hub stop: %@", e.reason); return NO; }
    return YES;
}
#pragma mark 監視
- (void)second:(double)now {
    if (_state == MKIdle) return;
    _remaining = MAX(0, _deadline - now);
    if (_remaining <= 0) { [self stop:[MKSpan(_limit) stringByAppendingString:@"たったため自動停止しました。"] back:YES]; return; }
    NSString *b = gEnv(); if (b) { [self stop:[b stringByAppendingString:@"安全のため停止しました。"]]; return; }
    if (![self checkScreens]) return;
    if (_state == MKPreparing && now - _tHub > 20) { [self fail:@"20秒以内に映像が届きませんでした。"]; return; }
    [self changed];
}
- (BOOL)checkScreens { // 続けられない変化なら停止して NO
    if (_state == MKIdle) return NO;
    if (_request.transport && !MKQualifies(MKScreen(_request.output))) { [self stop:@"出力先の画面が外れたか変わったため停止しました。"]; return NO; }
    if (!_request.useVirtual && !MKScreen(_request.source)) { [self stop:@"ウィンドウを置いた画面が外れたため停止しました。"]; return NO; }
    if (_virtualID && !MKScreen(_virtualID)) { [self stop:@"仮想画面がなくなったため停止しました。"]; return NO; }
    if (_screensMoved) _screensMoved();
    return _state != MKIdle;
}
- (void)fail:(NSString *)m { [self stop:[@"停止しました: " stringByAppendingString:m]]; }
- (void)note:(NSString *)m { if (_state == MKIdle) { _message = m; [self changed]; } }
- (void)stop:(NSString *)m { [self stop:m back:NO]; }
// 操作を止める -> 窓を元へ戻す -> 仮想画面を片付ける -> 出力を閉じる -> (back の時だけ) 操作パネルを出す、の順
- (void)stop:(NSString *)m back:(BOOL)back {
    if (_state == MKIdle) return;
    _state = MKIdle; _message = m; NSUInteger g = ++_gen; MKRequest *r = _request;
    [_second invalidate]; [_pulse invalidate]; _second = _pulse = nil;
    [self closeLink]; BOOL restored = [self closeHub];
    VPDisplay *e = _engine; _engine = nil; [e stop];
    if (_closeView) _closeView();
    if (e) { _cleaning = YES; [self watchResidueAfter:_residueDelay]; }
    _virtualID = 0; _scaleText = _quality = nil; _remaining = 0; _dirty = NO; _linkNote = nil;
    if (_activity) { [NSProcessInfo.processInfo endActivity:_activity]; _activity = nil; }
    [self changed];
    if (back && restored && r.transport && !r.useVirtual && _state == MKIdle && _gen == g && _onReturn) _onReturn(r);
}
// 仮想画面が残っていないかを読み取りだけで確かめ、残っていれば隠さず知らせる
- (void)watchResidueAfter:(double)sec {
    NSUInteger k = ++_watch; __weak typeof(self) w = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MKSession *S = w; if (S && S->_watch == k) [S checkResidue]; });
}
- (void)checkResidue {
    if (_engine) return;
    NSArray *a = gLab(); _cleaning = NO;
    _residue = a.count ? [NSString stringWithFormat:@"仮想画面（ID %@）が残っています。作業を保存してログアウトすると消える見込みです。", [a componentsJoinedByString:@", "]] : nil;
    if (a.count) [self watchResidueAfter:5];
    [self changed];
}
@end

#pragma mark - 部品
static NSColor *C(uint32_t h) { return [NSColor colorWithSRGBRed:((h >> 16) & 255) / 255. green:((h >> 8) & 255) / 255. blue:(h & 255) / 255. alpha:1]; }
@interface MKOverlay : NSPanel @end // 出力面。フォーカスを奪わず、下の画面を完全に覆う
@implementation MKOverlay
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)r toScreen:(NSScreen *)s { return r; }
@end
static MKOverlay *MKMakeOverlay(NSRect frame) {
    MKOverlay *w = [[MKOverlay alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    w.floatingPanel = YES; w.hidesOnDeactivate = NO; w.becomesKeyOnlyIfNeeded = YES; w.releasedWhenClosed = NO;
    w.opaque = YES; w.hasShadow = NO; w.movable = NO; w.animationBehavior = NSWindowAnimationBehaviorNone; w.backgroundColor = C(0x0B0D10);
    w.level = NSMainMenuWindowLevel + 1;
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
    [w setFrame:frame display:NO];
    return w;
}
@interface MKFlip : NSView @end
@implementation MKFlip
- (BOOL)isFlipped { return YES; }
@end
@interface MKSurface : MKFlip @end // 映像を出すだけ。クリックは背後へも対象へも流さない
@implementation MKSurface
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        CALayer *l = [CALayer layer]; l.contentsGravity = kCAGravityResizeAspect; l.backgroundColor = C(0x0B0D10).CGColor;
        l.actions = @{@"contents": NSNull.null, @"bounds": NSNull.null}; self.layer = l; self.wantsLayer = YES;
    }
    return self;
}
- (void)show:(CGImageRef)i exact:(BOOL)exact {
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.layer.magnificationFilter = exact ? kCAFilterNearest : kCAFilterLinear;
    self.layer.minificationFilter = exact ? kCAFilterNearest : kCAFilterTrilinear;
    self.layer.contents = (__bridge id)i;
    [CATransaction commit];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e {}
- (void)rightMouseDown:(NSEvent *)e {}
- (void)scrollWheel:(NSEvent *)e {}
@end
@interface MKStopButton : NSButton @end // 他のアプリが前面のままでも一度のクリックで効く
@implementation MKStopButton
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)r {
    [(self.highlighted ? C(0x9E2A22) : C(0xD0392E)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:12 yRadius:12] fill];
    NSDictionary *a = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:20], NSForegroundColorAttributeName: NSColor.whiteColor};
    NSSize z = [self.title sizeWithAttributes:a];
    [self.title drawAtPoint:NSMakePoint(round((NSWidth(self.bounds) - z.width) / 2), round((NSHeight(self.bounds) - z.height) / 2)) withAttributes:a];
}
@end
static NSTextField *MKLabel(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *l = [NSTextField wrappingLabelWithString:s]; l.selectable = NO; l.textColor = color ?: NSColor.labelColor;
    l.font = [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
    return l;
}
static NSStackView *MKRow(NSArray<NSView *> *v) { NSStackView *s = [NSStackView stackViewWithViews:v]; s.spacing = 8; return s; }
static NSBox *MKCard(NSArray<NSView *> *rows, CGFloat width) {
    NSStackView *s = [NSStackView stackViewWithViews:rows]; s.orientation = NSUserInterfaceLayoutOrientationVertical; s.alignment = NSLayoutAttributeLeading; s.spacing = 10;
    s.edgeInsets = NSEdgeInsetsMake(14, 16, 14, 16); s.translatesAutoresizingMaskIntoConstraints = NO;
    NSBox *b = [NSBox new]; b.boxType = NSBoxCustom; b.titlePosition = NSNoTitle; b.cornerRadius = 12; b.borderWidth = 1;
    b.borderColor = NSColor.separatorColor; b.fillColor = NSColor.controlBackgroundColor; b.contentViewMargins = NSZeroSize;
    NSView *c = b.contentView; [c addSubview:s];
    [NSLayoutConstraint activateConstraints:@[[s.topAnchor constraintEqualToAnchor:c.topAnchor], [s.bottomAnchor constraintEqualToAnchor:c.bottomAnchor],
        [s.leadingAnchor constraintEqualToAnchor:c.leadingAnchor], [s.trailingAnchor constraintEqualToAnchor:c.trailingAnchor], [b.widthAnchor constraintEqualToConstant:width]]];
    return b;
}

#pragma mark - 操作パネル
static const CGFloat kPanelW = 500, kCardW = 460, kLabelW = 104, kFieldW = 312;
static NSString *const kVirtualTag = @"virtual", *const kAutoTag = @"auto";
enum { MKUnset = 0, MKSkip = 1, MKLost = 2 }; // 窓の一覧の項目の tag。未選択か普通の窓 / 使わないと明示 / 選んだ窓が消えた
@interface MKController : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic) MKSession *session;
@property (nonatomic) NSWindow *panel, *output;
@property (nonatomic) MKSurface *surface;
@property (nonatomic) MKStopButton *exitButton;
@property (nonatomic) NSTextField *leftLabel, *statusLabel;
@property (nonatomic, readonly) NSTextField *receiver; // 操作パネル側の受信状況
@property (nonatomic, readonly) NSTextField *registered; // 登録済みと未登録の役割
@property (nonatomic, readonly) NSTextField *keysHelp;   // iPadのキーと Haas の説明
@property (nonatomic, readonly) NSArray<NSPopUpButton *> *windows;
@property (nonatomic, readonly) NSPopUpButton *outputs, *sources;
@property (nonatomic, readonly) NSButton *goButton, *previewButton, *stopButton, *controlBox, *askSC, *askAX;
@property (nonatomic, readonly) NSSegmentedControl *roles;
@property (nonatomic, copy) BOOL (^confirm)(void); // 仮想画面の警告。YES の時だけ作る
@property (nonatomic, copy) void (^onQuit)(void);
@end
@implementation MKController {
    NSTextField *_badge, *_msg, *_okSC, *_okAX, *_note; NSBox *_perm; NSButton *_reload; id _keys; NSMutableArray *_signals; NSStatusItem *_item;
    NSAlert *_alert; BOOL _quitting;
}
- (NSButton *)button:(NSString *)t action:(SEL)a { return [NSButton buttonWithTitle:t target:self action:a]; }
- (instancetype)init {
    if ((self = [super init])) {
        _session = [MKSession new]; __weak typeof(self) w = self;
        _session.onChange = ^{ [w finishQuit]; [w refresh]; };
        _session.openView = ^BOOL(MKRequest *r) { return [w open:r]; };
        _session.closeView = ^{ [w closeOutput]; };
        _session.screensMoved = ^{ [w followOutput]; };
        _session.onReturn = ^(MKRequest *r) { [w bringBack:r]; };
        _session.onImage = ^(CGImageRef i) { MKController *s = w; [s.surface show:i exact:s.session.request.transport]; };
        _confirm = ^BOOL { return [w askExperiment]; };
        _onQuit = ^{ [NSApp terminate:nil]; };
        [self buildPanel];
    }
    return self;
}
- (NSPopUpButton *)popup:(SEL)a {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; p.target = self; p.action = a; p.menu.autoenablesItems = NO; p.autoenablesItems = NO;
    ((NSPopUpButtonCell *)p.cell).lineBreakMode = NSLineBreakByTruncatingMiddle;
    [p.widthAnchor constraintEqualToConstant:kFieldW].active = YES;
    return p;
}
- (NSStackView *)field:(NSString *)t view:(NSView *)v {
    NSTextField *l = MKLabel(t, 13, NSFontWeightRegular, NSColor.secondaryLabelColor); [l.widthAnchor constraintEqualToConstant:kLabelW].active = YES;
    return MKRow(@[l, v]);
}
- (NSStackView *)permission:(NSString *)t why:(NSString *)why status:(NSTextField *)st button:(NSButton *)b {
    NSStackView *text = [NSStackView stackViewWithViews:@[MKLabel(t, 13, NSFontWeightMedium, nil), MKLabel(why, 11, NSFontWeightRegular, NSColor.secondaryLabelColor)]];
    text.orientation = NSUserInterfaceLayoutOrientationVertical; text.alignment = NSLayoutAttributeLeading; text.spacing = 2;
    [text.widthAnchor constraintEqualToConstant:kCardW - 32 - 8 - 82].active = YES;
    return MKRow(@[text, st, b]);
}
- (void)buildPanel {
    _badge = MKLabel(@"", 13, NSFontWeightSemibold, nil); _msg = MKLabel(@"", 13, NSFontWeightRegular, nil);
    _note = MKLabel([NSString stringWithFormat:@"開始すると、選んだウィンドウだけを移動し、停止すると元へ戻します。%@で自動停止します。このパネルが前面ならEscでも停止できます。", MKSpan(_session.limit)], 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _receiver = MKLabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor); _receiver.maximumNumberOfLines = 3; _receiver.hidden = YES;
    for (NSTextField *l in @[_msg, _receiver, _note]) { l.preferredMaxLayoutWidth = kCardW; [l.widthAnchor constraintEqualToConstant:kCardW].active = YES; }
    _okSC = MKLabel(@"✓ 許可済み", 12, NSFontWeightMedium, NSColor.systemGreenColor); _okAX = MKLabel(@"✓ 許可済み", 12, NSFontWeightMedium, NSColor.systemGreenColor);
    _askSC = [self button:@"許可する…" action:@selector(askSC:)]; _askAX = [self button:@"許可する…" action:@selector(askAX:)];
    _perm = MKCard(@[[self permission:@"画面収録" why:@"選んだウィンドウの映像を取り込むため" status:_okSC button:_askSC],
                     [self permission:@"アクセシビリティ" why:@"選んだウィンドウの配置と操作のため" status:_okAX button:_askAX]], kCardW);
    // 窓
    NSMutableArray *p = [NSMutableArray new], *rows = [NSMutableArray new];
    _reload = [self button:@"一覧を更新" action:@selector(reloadChoices:)]; _reload.controlSize = NSControlSizeSmall; _reload.font = [NSFont systemFontOfSize:11];
    NSTextField *h1 = MKLabel(@"表示するウィンドウ", 13, NSFontWeightSemibold, nil); [h1.widthAnchor constraintEqualToConstant:kCardW - 32 - 8 - 70].active = YES;
    [rows addObject:MKRow(@[h1, _reload])];
    for (int r = 1; r <= 3; r++) { NSPopUpButton *b = [self popup:@selector(picked:)]; [p addObject:b]; [rows addObject:[self field:kRoleName[r] view:b]]; }
    _registered = MKLabel(@"", 12, NSFontWeightMedium, nil);
    NSTextField *how = MKLabel(@"候補が1つだけなら自動で選びます。外す時は「使わない」を選んでください。", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    for (NSTextField *l in @[_registered, how]) { l.preferredMaxLayoutWidth = kCardW - 32; [l.widthAnchor constraintEqualToConstant:kCardW - 32].active = YES; [rows addObject:l]; }
    _windows = p; NSBox *win = MKCard(rows, kCardW);
    // 画面
    _outputs = [self popup:@selector(picked:)]; _sources = [self popup:@selector(picked:)];
    _controlBox = [NSButton checkboxWithTitle:@"iPadからの操作を受け付ける" target:self action:@selector(toggleControl:)]; _controlBox.state = NSControlStateValueOn;
    _keysHelp = MKLabel(@"iPadの矢印、Backspace、Returnなどのキーは、表示中のウィンドウへ届きます。Haasの録音の切替と取消は、このMacでHaasを起動しておくと使えます。", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _keysHelp.preferredMaxLayoutWidth = kCardW - 32; [_keysHelp.widthAnchor constraintEqualToConstant:kCardW - 32].active = YES;
    NSBox *scr = MKCard(@[MKLabel(@"画面", 13, NSFontWeightSemibold, nil), [self field:@"iPadへの出力" view:_outputs], [self field:@"窓を置く画面" view:_sources], _controlBox, _keysHelp], kCardW);
    // 実行
    _roles = [NSSegmentedControl segmentedControlWithLabels:@[kRoleName[1], kRoleName[2], kRoleName[3]] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(pickRole:)];
    _roles.selectedSegment = 0; _roles.controlSize = NSControlSizeLarge; _roles.segmentDistribution = NSSegmentDistributionFillEqually;
    [_roles.widthAnchor constraintEqualToConstant:kCardW].active = YES;
    _goButton = [self button:@"iPadへ表示" action:@selector(go:)]; _goButton.keyEquivalent = @"\r";
    _previewButton = [self button:@"Macで確認" action:@selector(preview:)]; _stopButton = [self button:@"停止" action:@selector(stop:)];
    for (NSButton *b in @[_goButton, _previewButton, _stopButton]) b.controlSize = NSControlSizeLarge;
    NSStackView *run = MKRow(@[_goButton, _previewButton, _stopButton]); run.distribution = NSStackViewDistributionFillEqually; [run.widthAnchor constraintEqualToConstant:kCardW].active = YES;
    NSStackView *v = [NSStackView stackViewWithViews:@[_badge, _msg, _receiver, _perm, win, scr, _roles, run, _note]];
    v.orientation = NSUserInterfaceLayoutOrientationVertical; v.alignment = NSLayoutAttributeLeading; v.spacing = 14; v.edgeInsets = NSEdgeInsetsMake(18, 20, 18, 20);
    [v setCustomSpacing:4 afterView:_badge];
    _panel = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kPanelW, 560) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:YES];
    _panel.title = [@"MiniKVM Portrait v" stringByAppendingString:kVersion]; _panel.releasedWhenClosed = NO; _panel.delegate = self; _panel.contentView = v;
    [self reloadScreens]; [self reloadChoices:nil];
}
- (void)fitPanel {
    double h = ceil(_panel.contentView.fittingSize.height), now = [_panel contentRectForFrameRect:_panel.frame].size.height;
    if (fabs(h - now) < 1) return;
    NSPoint top = {NSMinX(_panel.frame), NSMaxY(_panel.frame)};
    [_panel setContentSize:NSMakeSize(kPanelW, h)]; [_panel setFrameTopLeftPoint:top];
}
#pragma mark 選択肢
- (void)add:(NSString *)t to:(NSPopUpButton *)p object:(id)o enabled:(BOOL)e {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:t action:nil keyEquivalent:@""]; i.representedObject = o; i.enabled = e; [p.menu addItem:i];
}
// 同じ窓が残っていれば選択を保つ。消えていたら未選択へ戻し、選び直すまでは候補が1つでも自動では選ばない。
// まだ何も選んでいない役割は、候補がちょうど1つの時だけ選ぶ。「使わない」は選び直すまで保つ。
- (void)reloadChoices:(id)x {
    if (_session.state != MKIdle) return;
    NSArray<NSDictionary *> *all = [_session choices]; NSMutableArray *lost = [NSMutableArray new];
    for (int r = 1; r <= 3; r++) {
        NSPopUpButton *p = _windows[r - 1]; NSDictionary *old = p.selectedItem.representedObject; NSInteger was = p.selectedItem.tag;
        NSArray *mine = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *d, id b) { return [d[@"role"] isEqual:@(r)]; }]];
        NSCountedSet *names = [NSCountedSet setWithArray:[mine valueForKey:@"title"]];
        [p removeAllItems]; [self add:mine.count ? @"選んでください" : @"ウィンドウがありません" to:p object:nil enabled:NO]; [p selectItemAtIndex:0];
        for (NSDictionary *d in mine) {
            BOOL plain = [d[@"title"] length] && [names countForObject:d[@"title"]] == 1; // 同名と無題は窓番号で区別する
            [self add:plain ? d[@"title"] : [NSString stringWithFormat:@"%@  #%@", [d[@"title"] length] ? d[@"title"] : @"（無題）", d[@"wid"]] to:p object:d enabled:YES];
            if (MKSame(old, d)) [p selectItem:p.lastItem];
        }
        [p.menu addItem:NSMenuItem.separatorItem]; [self add:@"使わない" to:p object:nil enabled:YES]; p.lastItem.tag = MKSkip;
        BOOL gone = old && !p.selectedItem.representedObject; if (gone) [lost addObject:kRoleName[r]];
        if (was == MKSkip) [p selectItem:p.lastItem];
        else if (gone || was == MKLost) { NSMenuItem *i = [p itemAtIndex:0]; i.tag = MKLost; if (mine.count) i.title = @"選び直してください"; }
        else if (!old && mine.count == 1) [p selectItemAtIndex:1];
    }
    if (lost.count) [_session note:[NSString stringWithFormat:@"%@のウィンドウが見つからなくなりました。選び直してください。", [lost componentsJoinedByString:@"、"]]];
    [self refresh];
}
- (void)reloadScreens {
    id oldOut = _outputs.selectedItem.representedObject, oldSrc = _sources.selectedItem.representedObject ?: kAutoTag;
    [_outputs removeAllItems]; [self add:@"選んでください" to:_outputs object:nil enabled:YES]; [_outputs selectItemAtIndex:0];
    for (NSScreen *s in gScreens()) {
        MKFacts f = gFacts(s); if (f.lab) continue;
        BOOL ok = MKQualifies(s);
        [self add:[NSString stringWithFormat:@"%@  %zu×%zu%@", s.localizedName, f.pw, f.ph, ok ? @"" : @"（対象外）"] to:_outputs object:@(MKID(s)) enabled:ok];
        if (ok && [oldOut isEqual:@(MKID(s))]) [_outputs selectItem:_outputs.lastItem];
    }
    NSScreen *sole = MKSoleOutput();
    if (!_outputs.selectedItem.representedObject && sole) [_outputs selectItemAtIndex:[_outputs indexOfItemWithRepresentedObject:@(MKID(sole))]];
    [_sources removeAllItems]; [self add:@"自動" to:_sources object:kAutoTag enabled:YES];
    for (NSScreen *s in gScreens()) if (!gFacts(s).lab) [self add:[NSString stringWithFormat:@"%@%@", s.localizedName, s.backingScaleFactor >= 2 ? @"（Retina）" : @""] to:_sources object:@(MKID(s)) enabled:YES];
    [_sources.menu addItem:NSMenuItem.separatorItem]; [self add:@"実験: 仮想画面を作って置く…" to:_sources object:kVirtualTag enabled:YES];
    [_sources selectItemAtIndex:MAX(0, [_sources indexOfItemWithRepresentedObject:oldSrc])];
}
- (CGDirectDisplayID)outputID { return [_outputs.selectedItem.representedObject unsignedIntValue]; }
- (NSDictionary<NSNumber *, NSDictionary *> *)picks { // 役割 -> 今選んでいる窓
    NSMutableDictionary *c = [NSMutableDictionary new];
    for (int i = 0; i < 3; i++) { NSDictionary *d = _windows[i].selectedItem.representedObject; if (d) c[@(i + 1)] = d; }
    return c;
}
- (MKRequest *)makeRequest:(BOOL)transport {
    MKRequest *r = [MKRequest new];
    id src = _sources.selectedItem.representedObject;
    r.choices = self.picks; r.role = (int)_roles.selectedSegment + 1; r.transport = transport; r.output = transport ? self.outputID : 0;
    r.useVirtual = [src isEqual:kVirtualTag]; r.control = _controlBox.state == NSControlStateValueOn;
    r.source = r.useVirtual ? 0 : [src isEqual:kAutoTag] ? MKID(MKAutoSource(self.outputID)) : [src unsignedIntValue];
    return r;
}
- (void)picked:(id)x { [_session note:nil]; [self refresh]; }
- (void)pickRole:(id)x { if (_session.state != MKIdle) [_session switchTo:(int)_roles.selectedSegment + 1]; else [_session note:nil]; [self refresh]; }
- (void)toggleControl:(id)x { [_session setControl:_controlBox.state == NSControlStateValueOn]; [self refresh]; }
- (void)askSC:(id)x { gAskSC(); [self refresh]; }
- (void)askAX:(id)x { gAskAX(); [self refresh]; }
#pragma mark 出力窓
- (BOOL)open:(MKRequest *)r {
    [self closeOutput];
    if (r.transport) {
        NSScreen *s = MKScreen(r.output); if (!s) return NO;
        _output = MKMakeOverlay(s.frame);
        MKFlip *c = [[MKFlip alloc] initWithFrame:NSMakeRect(0, 0, VOW, VOH)]; _surface = [[MKSurface alloc] initWithFrame:c.bounds]; [c addSubview:_surface];
        // 停止ボタンと文字は左余白の上側だけ。左の目印(y512-895)、映像(x292-2267)、右の帯には重ねない
        _exitButton = [[MKStopButton alloc] initWithFrame:NSMakeRect(24, 40, 244, 60)]; _exitButton.title = @"停止"; _exitButton.bordered = NO; _exitButton.target = self; _exitButton.action = @selector(stop:);
        [c addSubview:_exitButton];
        _leftLabel = MKLabel(@"", 16, NSFontWeightRegular, C(0xB9C3CE)); _leftLabel.frame = NSMakeRect(24, 116, 244, 160); [c addSubview:_leftLabel];
        _statusLabel = MKLabel(@"", 16, NSFontWeightRegular, NSColor.whiteColor); _statusLabel.frame = NSMakeRect(24, 284, 244, 216); _statusLabel.cell.truncatesLastVisibleLine = YES; [c addSubview:_statusLabel];
        _output.contentView = c;
        CGImageRef b = VPComposeImage(NULL, _output.colorSpace.CGColorSpace, 0, 0, 0, NO, 0); [_surface show:b exact:YES]; CGImageRelease(b);
    } else {
        NSRect vis = (_panel.screen ?: NSScreen.mainScreen).visibleFrame, p = _panel.frame; double a = (double)VPW / VPH;
        double h = MIN(vis.size.height * 0.85, VPH / 2.), wd = MIN(h * a, vis.size.width * 0.8), x = NSMaxX(p) + 16; h = wd / a;
        if (x + wd > NSMaxX(vis)) x = NSMinX(p) - 16 - wd;
        if (x < NSMinX(vis)) x = NSMaxX(vis) - wd;
        _output = [[NSWindow alloc] initWithContentRect:NSMakeRect(round(x), round(MAX(NSMinY(vis), MIN(NSMaxY(vis) - h - 28, NSMaxY(p) - h - 28))), wd, h)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        _output.releasedWhenClosed = NO; _output.contentAspectRatio = NSMakeSize(VPW, VPH); _output.contentMinSize = NSMakeSize(270, 370.5); _output.title = @"Macで確認";
        _output.contentView = _surface = [[MKSurface alloc] initWithFrame:NSMakeRect(0, 0, wd, h)];
    }
    _output.delegate = self; _surface.layer.contentsScale = _output.backingScaleFactor; _session.outSpace = _output.colorSpace;
    if (!gHeadless) {
        [_output orderFrontRegardless];
        NSSize z = [_surface convertSizeToBacking:_surface.bounds.size];
        if (r.transport && (fabs(z.width) != VOW || fabs(z.height) != VOH)) return NO; // 等倍でなければ中止
        _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength]; _item.button.title = @"縦 ●";
        NSMenu *m = [NSMenu new]; [m addItemWithTitle:@"表示を停止" action:@selector(stop:) keyEquivalent:@""].target = self; _item.menu = m;
    }
    return YES;
}
- (void)followOutput { // 配置だけが変わった時は追従する。大きさが変わった時は checkScreens が止める
    NSScreen *s = _session.request.transport ? MKScreen(_session.request.output) : nil;
    if (_output && s && !NSEqualRects(_output.frame, s.frame)) { [_output setFrame:s.frame display:!gHeadless]; _session.outSpace = _output.colorSpace; }
}
- (void)closeOutput {
    if (_item) { [NSStatusBar.systemStatusBar removeStatusItem:_item]; _item = nil; }
    _output.delegate = nil; [_output orderOut:nil]; [_output close]; _output = nil; _surface = nil; _exitButton = nil; _leftLabel = _statusLabel = nil;
}
// iPadのKVM画面から「iPadへ表示」を押し直せるよう、出力していた画面へ操作パネルを出す。その場で一度だけ判断し、後から出すことはない
- (void)bringBack:(MKRequest *)r {
    if (_quitting || _session.state != MKIdle || !r.transport || r.useVirtual || gEnv()) return;
    NSScreen *s = MKScreen(r.output); if (MKQualifies(s)) gRaise(_panel, s);
}
#pragma mark 操作
- (NSAlert *)experimentAlert { // Return も Esc も「キャンセル」。続行は明示的なクリックだけ
    NSAlert *a = [NSAlert new]; a.alertStyle = NSAlertStyleCritical; a.messageText = @"仮想画面を作って表示しますか？";
    a.informativeText = @"Macに仮想の画面が1枚追加され、選んだウィンドウをそこへ移します。ほかの窓の位置が変わることもあります。\n\n"
        @"停止すると、ウィンドウを元へ戻してから仮想画面を片付けます。実機のmacOS 14.5では、終了後も仮想画面が残り、ログアウトが必要になった例があります。先に作業中の書類を保存してください。\n\n"
        @"2倍表示にできない時は、1倍の代替表示になります。普段は「自動」で足ります。";
    [a addButtonWithTitle:@"キャンセル"].keyEquivalent = @"\r";
    NSButton *go = [a addButtonWithTitle:@"理解して作る"]; go.keyEquivalent = @""; go.hasDestructiveAction = YES;
    return a;
}
- (BOOL)askExperiment {
    if (gHeadless || _alert) return NO;
    _alert = [self experimentAlert]; NSModalResponse r = [_alert runModal]; [_alert.window orderOut:nil]; _alert = nil;
    return r == NSAlertSecondButtonReturn;
}
- (void)begin:(BOOL)transport {
    if (_session.state != MKIdle) return;
    _quitting = NO; MKRequest *r = [self makeRequest:transport];
    // 始められない状態なら警告を出すまでもなく断る。start でもう一度確かめる
    if (r.useVirtual && ![_session problem:r] && !_confirm()) return;
    [_session start:r]; [self refresh];
}
- (void)go:(id)x { [self begin:YES]; }
- (void)preview:(id)x { [self begin:NO]; }
- (void)stop:(id)x { [_session stop:@"停止しました。"]; }
// 仮想画面を使った後は、消えたことを確かめてから終わる。残っていれば知らせ、もう一度押せば終わる。
- (void)quit:(id)x {
    if (_quitting) { _quitting = NO; _onQuit(); return; }
    [_session stop:@"終了します。"];
    if (!_session.cleaning) { _onQuit(); return; }
    _quitting = YES; [self refresh];
}
- (void)finishQuit {
    if (!_quitting || _session.cleaning) return;
    _quitting = NO; if (!_session.residue) _onQuit();
}
- (NSEvent *)handleKey:(NSEvent *)e { // 自アプリが前面の時だけ届く
    if (e.keyCode != 53) return e;
    if (_alert) { [NSApp stopModalWithCode:NSAlertFirstButtonReturn]; return nil; }
    if (_session.state == MKIdle) return e;
    [self stop:nil]; return nil;
}
// 停止中に次にすることを一つだけ示す
- (NSString *)nextStep {
    if (!gSC() || !gAX()) return @"はじめに、下の2つを許可してください。許可した後にアプリの開き直しが必要な場合があります。";
    int r = (int)_roles.selectedSegment;
    if (!_windows[r].selectedItem.representedObject) return [NSString stringWithFormat:self.picks.count ? @"%@は未登録です。ウィンドウを選ぶか、下で最初に表示する役割を変えてください。" : @"最初に表示する%@のウィンドウを選んでください。", kRoleName[r + 1]];
    if (!self.outputID) return @"「iPadへの出力」に、KVMへつないだ2560×1440の画面を選んでください。";
    return @"準備ができました。";
}
- (NSString *)registeredText:(NSDictionary *)c {
    NSMutableArray *yes = [NSMutableArray new], *no = [NSMutableArray new];
    for (int r = 1; r <= 3; r++) [(c[@(r)] ? yes : no) addObject:kRoleName[r]];
    NSString *(^list)(NSArray *) = ^(NSArray *a) { return a.count ? [a componentsJoinedByString:@"、"] : @"なし"; };
    return [NSString stringWithFormat:@"登録済み（iPadで切り替え可）: %@\n未登録（切り替え不可）: %@", list(yes), list(no)];
}
- (NSAttributedString *)statusText { // 余白用。離れても読めるよう数を大きく白く出す
    NSMutableAttributedString *t = [NSMutableAttributedString new];
    void (^add)(NSString *, CGFloat, NSFontWeight, uint32_t) = ^(NSString *s, CGFloat size, NSFontWeight w, uint32_t c) {
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:w], NSForegroundColorAttributeName: C(c)}]];
    };
    add(@"iPadからの受信\n", 14, NSFontWeightRegular, 0xB9C3CE);
    if (!_session.controlOn) { add(@"停止中", 20, NSFontWeightBold, 0xFFFFFF); return t; }
    add([NSString stringWithFormat:@"受信キー  %lu\n有効な命令  %lu\n", _session.downCount, _session.packetCount], 20, NSFontWeightBold, 0xFFFFFF);
    add(@"最後のスクロール\n", 14, NSFontWeightRegular, 0xB9C3CE); add(_session.scrollText, 16, NSFontWeightSemibold, 0xFFFFFF);
    return t;
}
- (void)refresh {
    if (!_panel) return;
    MKState s = _session.state; BOOL on = s != MKIdle, sc = gSC(), ax = gAX();
    _okSC.hidden = !sc; _askSC.hidden = sc; _okAX.hidden = !ax; _askAX.hidden = ax; _perm.hidden = sc && ax;
    NSString *left = [@"残り " stringByAppendingString:MKClock(_session.remaining)];
    _badge.stringValue = s == MKIdle ? @"○ 停止中" : s == MKPreparing ? @"◐ 準備中" : [NSString stringWithFormat:@"● %@を表示中   %@%@", kRoleName[_session.role], left, _session.quality.length ? [@"   " stringByAppendingString:_session.quality] : @""];
    _badge.textColor = @[NSColor.secondaryLabelColor, NSColor.systemOrangeColor, NSColor.systemGreenColor][s];
    NSString *m = _quitting ? @"仮想画面が消えたことを確かめてから終了します。" : _session.message.length ? _session.message : [self nextStep];
    if (!on && _session.cleaning && !_quitting) m = [m stringByAppendingString:@"仮想画面が消えたか確認しています…"];
    if (!on && _session.residue) m = [m stringByAppendingFormat:@"\n%@", _session.residue];
    if (on && _session.scaleText) m = [m stringByAppendingFormat:@"\n仮想画面: %@", _session.scaleText];
    _msg.stringValue = m;
    _registered.stringValue = [self registeredText:on ? _session.request.choices : self.picks];
    for (NSPopUpButton *p in _windows) p.enabled = !on && sc && ax;
    _outputs.enabled = _sources.enabled = !on; _reload.enabled = !on && sc && ax;
    NSScreen *a = MKAutoSource(self.outputID); [_sources itemAtIndex:0].title = a ? [NSString stringWithFormat:@"自動（%@）", a.localizedName] : @"自動";
    if (on) _roles.selectedSegment = _session.role - 1;
    for (int r = 0; r < 3; r++) [_roles setEnabled:!on || (s == MKLive && _session.request.choices[@(r + 1)] != nil) forSegment:r];
    BOOL chosen = sc && ax && _windows[_roles.selectedSegment].selectedItem.representedObject != nil;
    _goButton.enabled = !on && chosen && self.outputID; _previewButton.enabled = !on && chosen; _stopButton.enabled = on;
    _controlBox.enabled = !on || _session.request.transport;
    if (s == MKLive && _session.request.transport) _controlBox.state = _session.controlOn ? NSControlStateValueOn : NSControlStateValueOff;
    _leftLabel.stringValue = [NSString stringWithFormat:@"MiniKVM Portrait v%@\n\n%@\n%@\n\n%@", kVersion, kRoleName[_session.role], left, _session.armed ? @"iPadから操作できます" : _session.controlOn ? @"操作の準備中" : @"表示のみ"];
    if (_statusLabel) _statusLabel.attributedStringValue = [self statusText];
    _receiver.hidden = !on || !_session.controlOn;
    if (!_receiver.hidden) _receiver.stringValue = [NSString stringWithFormat:@"受信キー %lu / 有効な命令 %lu\n最後のスクロール: %@", _session.downCount, _session.packetCount, _session.scrollText];
    [self fitPanel];
}
#pragma mark ライフサイクル
- (BOOL)windowShouldClose:(NSWindow *)w { if (w != _panel) return YES; [self quit:nil]; return NO; }
- (void)windowWillClose:(NSNotification *)n { if (n.object == _output) [_session stop:@"確認用の窓を閉じたため停止しました。"]; }
- (void)screensChanged:(NSNotification *)n { [_session checkScreens]; [self reloadScreens]; [self refresh]; }
- (void)suspended:(NSNotification *)n { [_session stop:@"画面のロック、休止、またはユーザ切替のため停止しました。"]; }
- (void)applicationDidBecomeActive:(NSNotification *)n { [self reloadChoices:nil]; }
- (void)observe {
    __weak typeof(self) w = self;
    _keys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) { MKController *s = w; return s ? [s handleKey:e] : e; }];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screensChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    for (NSString *x in @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceWillSleepNotification])
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(suspended:) name:x object:nil];
    // 非公開の通知名。届かない場合も、毎秒の gEnv 確認でロックを検出する。
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(suspended:) name:@"com.apple.screenIsLocked" object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [self observe]; _signals = [NSMutableArray new];
    for (NSNumber *k in @[@SIGTERM, @SIGINT, @SIGHUP]) {
        signal(k.intValue, SIG_IGN);
        dispatch_source_t d = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, k.unsignedLongValue, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(d, ^{ [NSApp terminate:nil]; }); dispatch_resume(d); [_signals addObject:d];
    }
    [_session checkResidue]; // 以前の実験の残りがあれば知らせるだけ
    [_panel center]; [_panel makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)f { [_panel makeKeyAndOrderFront:nil]; return NO; }
- (void)applicationWillTerminate:(NSNotification *)n { [_session stop:@"終了します。"]; if (_keys) [NSEvent removeMonitor:_keys]; }
@end

#ifndef MK_TESTING
int main(void) {
    @autoreleasepool {
        NSApplication *a = NSApplication.sharedApplication; a.activationPolicy = NSApplicationActivationPolicyRegular;
        static MKController *c; c = [MKController new]; a.delegate = c;
        NSMenu *bar = [NSMenu new], *m = [NSMenu new]; NSMenuItem *i = [NSMenuItem new]; [bar addItem:i]; i.submenu = m;
        [m addItemWithTitle:@"MiniKVM Portrait を終了" action:@selector(quit:) keyEquivalent:@"q"].target = c; a.mainMenu = bar;
        [a run];
    }
    return 0;
}
#endif
