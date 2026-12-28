// MiniKVM Portrait Lab - Release: 操作パネル、デモ画面、描画、出力ウィンドウ
// 起動と「見本で試す」は画面構成に触れない。仮想画面は警告を読んで選んだ時だけ作る。
#import "../Engine/VPDisplayFallback.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>

#pragma mark - 幾何 (左上原点・物理ピクセル)
enum { VPW = 1440, VPH = 1976, VOW = 2560, VOH = 1440, VOX = 292, VMX = 96, VMY = 512, VMW = 64, VMH = 48 };
static const uint32_t kMargin = 0xFF0B0D10, kBlank = 0xFF1A1D22;
static const uint32_t kMarker[8] = {0xFF00FFFF, 0xFFFF00FF, 0xFFFFFF00, 0xFF00FF00, 0xFF0000FF, 0xFFFF0000, 0xFFFFFFFF, 0xFF00FFFF};
static BOOL gHeadless = NO; // テスト時は窓を一切表示しない

static inline CGPoint VPToOut(CGPoint uv) { return CGPointMake(VOX + VPH - 1 - uv.y, uv.x); }
static inline CGPoint VPToPortrait(CGPoint xy) { return CGPointMake(xy.y, VOX + VPH - 1 - xy.x); }

// 縦画像(BGRA)を右90度回転し x=292..2267 へ等倍配置。余白とマーカーも描く。
static void VPCompose(const uint32_t *src, uint32_t *dst) {
    for (size_t i = 0; i < (size_t)VOW * VOH; i++) dst[i] = kMargin;
    for (int b = 0; b < 8; b++)
        for (int y = 0; y < VMH; y++)
            for (int x = 0; x < VMW; x++) dst[(size_t)(VMY + b * VMH + y) * VOW + VMX + x] = kMarker[b];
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
static CGImageRef VPComposeImage(CGImageRef img, CGColorSpaceRef outSpace) CF_RETURNS_RETAINED {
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
    VPCompose(src, dst); free(src);
    CGDataProviderRef p = CGDataProviderCreateWithData(NULL, dst, (size_t)VOW * VOH * 4, VPFree);
    CGImageRef r = CGImageCreate(VOW, VOH, 8, 32, VOW * 4, outSpace ?: VPSRGB(), kBGRA, p, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(p);
    return r;
}
// ビュー座標(左上原点) -> 縦画像ピクセル。余白なら NO (uv は端に丸める)。
static BOOL VPHit(CGSize view, BOOL transport, CGPoint p, CGPoint *uv) {
    double cw = transport ? VOW : VPW, ch = transport ? VOH : VPH, s = MIN(view.width / cw, view.height / ch);
    if (!(s > 0)) return NO;
    CGPoint q = {floor((p.x - (view.width - cw * s) / 2) / s), floor((p.y - (view.height - ch * s) / 2) / s)};
    if (transport) q = VPToPortrait(q);
    BOOL in = q.x >= 0 && q.y >= 0 && q.x < VPW && q.y < VPH;
    *uv = CGPointMake(MAX(0, MIN(VPW - 1, q.x)), MAX(0, MIN(VPH - 1, q.y)));
    return in;
}
// ホイール量を縦画像の縦方向へ。回転表示では画面の右が縦画像の上になる。
static double VPWheel(double dx, double dy, BOOL transport) { return transport && fabs(dx) > fabs(dy) ? -dx : dy; }
static BOOL VPQualifies(size_t pw, size_t ph, double scale, CGSize pt, double rotation, BOOL isVirtual) {
    return !isVirtual && pw == VOW && ph == VOH && scale == 1 && pt.width == VOW && pt.height == VOH && rotation == 0;
}

// プレビューを操作パネルの横へ置く。入らなければ右端へ寄せる。
static NSRect VPPlace(NSRect vis, NSRect panel, NSSize z) {
    double x = NSMidX(vis) - z.width / 2, y = NSMidY(vis) - z.height / 2;
    if (NSIntersectsRect(vis, panel)) {
        x = NSMaxX(panel) + 16;
        if (x + z.width > NSMaxX(vis)) x = NSMinX(panel) - 16 - z.width;
        if (x < NSMinX(vis)) x = NSMaxX(vis) - z.width;
        y = MAX(NSMinY(vis), MIN(NSMaxY(vis) - z.height, NSMaxY(panel) - z.height));
    }
    return NSMakeRect(round(x), round(y), z.width, z.height);
}

#pragma mark - 仮想画面を作ってよいかの判定 (読み取りだけ。画面の設定は一切変えない)
static BOOL VPIsLabDisplay(CGDirectDisplayID d) { // どのビルドが作ったものでも、この試作の仮想画面なら YES
    if (CGDisplayVendorNumber(d) == 0x5650 && CGDisplayModelNumber(d) == 0x4C31) return YES;
    for (NSScreen *s in NSScreen.screens)
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == d && [s.localizedName hasPrefix:@"MiniKVM Portrait Lab"]) return YES;
    return NO;
}
static NSArray<NSNumber *> *VPLabDisplays(void) {
    CGDirectDisplayID ids[32]; uint32_t n = 0; NSMutableArray *a = [NSMutableArray new];
    if (CGGetOnlineDisplayList(32, ids, &n) == kCGErrorSuccess) for (uint32_t i = 0; i < n; i++) if (VPIsLabDisplay(ids[i])) [a addObject:@(ids[i])];
    return a;
}
// 作成・継続してはいけない理由。問題なければ nil。確認できない項目は「不可」とみなす。
static NSString *VPEnvProblem(NSDictionary *session, BOOL primaryAwake, BOOL primaryIsLab) {
    if (!session) return @"操作中のログイン画面を確認できません。";
    BOOL (^yes)(NSString *) = ^BOOL(NSString *k) { return [session[k] isKindOfClass:NSNumber.class] && [session[k] boolValue]; };
    // 非公開キー。ロック中だけ現れ、解除中は無いのが普通なので、値があって NO 以外ならロックとみなす。
    id lock = session[@"CGSSessionScreenIsLocked"];
    if (lock && !([lock isKindOfClass:NSNumber.class] && ![lock boolValue])) return @"画面がロックされています。";
    if (!yes((__bridge NSString *)kCGSessionOnConsoleKey) || !yes((__bridge NSString *)kCGSessionLoginDoneKey)) return @"このユーザの画面が操作中ではありません。";
    if (primaryIsLab) return @"仮想画面が主画面になっています。";
    if (!primaryAwake) return @"点灯している主画面がありません。";
    return nil;
}
static NSString *VPEnvBlocker(void) {
    CGDirectDisplayID m = CGMainDisplayID(); BOOL shown = NO;
    for (NSScreen *s in NSScreen.screens) shown |= [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == m;
    BOOL awake = m != kCGNullDirectDisplay && shown && CGDisplayIsOnline(m) && CGDisplayIsActive(m) && !CGDisplayIsAsleep(m);
    return VPEnvProblem(CFBridgingRelease(CGSessionCopyCurrentDictionary()), awake, VPIsLabDisplay(m));
}
// macOS 14.4以降は自アプリの窓だけを列挙できるため、画面収録の許可は要らない。それより前で未許可なら作成前に断る。
static BOOL VPNeedsNoPermission(void) { if (@available(macOS 14.4, *)) return YES; return NO; }
static NSString *VPSupportBlocker(void) {
    if (!NSClassFromString(@"CGVirtualDisplay")) return @"このmacOSには仮想画面の機能がありません。";
    if (!VPNeedsNoPermission() && !CGPreflightScreenCaptureAccess()) return @"仮想画面の実験にはmacOS 14.4以降が必要です。";
    return nil;
}
// テストで差し替える
static NSString *(*gEnv)(void) = VPEnvBlocker, *(*gSupport)(void) = VPSupportBlocker;
static NSArray<NSNumber *> *(*gLab)(void) = VPLabDisplays;
static NSString *VPLiveBlocker(void) {
    NSString *b = gSupport() ?: gEnv(); if (b) return b;
    NSArray *left = gLab();
    return left.count ? [NSString stringWithFormat:@"以前の仮想画面（ID %@）が残っています。", [left componentsJoinedByString:@", "]] : nil;
}

#pragma mark - デモの状態と描画 (720x988単位 = 1440x1976px)
static NSColor *C(uint32_t h) { return [NSColor colorWithSRGBRed:((h >> 16) & 255) / 255. green:((h >> 8) & 255) / 255. blue:(h & 255) / 255. alpha:1]; }
static const CGRect kBtn[3] = {{{24, 88}, {216, 52}}, {{252, 88}, {216, 52}}, {{480, 88}, {216, 52}}};
static const CGRect kRead = {{24, 256}, {672, 684}};
static void VPText(NSString *s, CGFloat x, CGFloat y, NSFont *f, NSColor *c) {
    [s drawAtPoint:NSMakePoint(x, y) withAttributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c}];
}

@interface VPLine : NSObject { @public CTLineRef line; double y, h; BOOL code; } @end
@implementation VPLine
- (void)dealloc { if (line) CFRelease(line); }
@end

@interface VPModel : NSObject
@property (nonatomic) NSInteger count, beat;
@property (nonatomic) BOOL autoScroll, mock, dirty, hasPointer;
@property (nonatomic) double pos, target;
@property (nonatomic) CGPoint pointer; // 縦画像ピクセル
@property (nonatomic, readonly) double maxPos;
@property (nonatomic, copy) NSString *mode; // 実際の表示方式 (見本 / 2倍 / 1倍)
@end
@implementation VPModel { NSMutableArray<VPLine *> *_lines; double _height, _startPos, _vel, _lastT; CGPoint _start; BOOL _down, _moved; CGImageRef _pat[4]; }
- (instancetype)init {
    if ((self = [super init])) { [self layout]; [self patterns]; _dirty = YES; }
    return self;
}
- (void)dealloc { for (int i = 0; i < 4; i++) CGImageRelease(_pat[i]); }
- (void)patterns { // 各312x128px: 縦線/横線/市松を1px、比較用に2px市松
    for (int k = 0; k < 4; k++) {
        CGContextRef c = CGBitmapContextCreate(NULL, 312, 128, 8, 312 * 4, VPSRGB(), kBGRA);
        uint32_t *p = CGBitmapContextGetData(c); size_t w = CGBitmapContextGetBytesPerRow(c) / 4;
        for (int y = 0; y < 128; y++) for (int x = 0; x < 312; x++) {
            int on = k == 0 ? x & 1 : k == 1 ? y & 1 : k == 2 ? (x + y) & 1 : ((x / 2) + (y / 2)) & 1;
            p[y * w + x] = on ? 0xFF000000 : 0xFFFFFFFF;
        }
        _pat[k] = CGBitmapContextCreateImage(c); CGContextRelease(c);
    }
}
- (void)add:(NSString *)s font:(NSFont *)f color:(uint32_t)c lead:(double)lead gap:(double)gap code:(BOOL)code {
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:s attributes:@{NSFontAttributeName: f, (id)kCTForegroundColorAttributeName: (id)C(c).CGColor}];
    CTTypesetterRef t = CTTypesetterCreateWithAttributedString((CFAttributedStringRef)a);
    for (CFIndex i = 0, n = a.length; i < n;) {
        CFIndex len = CTTypesetterSuggestLineBreak(t, i, kRead.size.width - 48);
        VPLine *l = [VPLine new]; l->line = CTTypesetterCreateLine(t, CFRangeMake(i, len));
        l->y = _height; l->h = lead; l->code = code; _height += lead; i += len;
        [_lines addObject:l];
    }
    CFRelease(t); _height += gap;
}
- (void)layout {
    _lines = [NSMutableArray new]; _height = 16;
    NSFont *h = [NSFont boldSystemFontOfSize:21], *b = [NSFont systemFontOfSize:16], *s = [NSFont systemFontOfSize:12], *m = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    NSArray *t = @[@"縦の画面で読む", @"細い線と小さな文字", @"指の動きと画面の動き", @"等倍であること", @"余白の役割", @"止めるための設計"];
    NSArray *p = @[
        @"夕方の机に縦長の画面を置くと、文章の流れが少し変わって見えます。行は短く、次の段落はすぐ下にあります。視線を大きく動かさずに読み進められるので、長い記録や手順書を確かめる作業に向いています。",
        @"漢字の「鬱」「鷹」「議」「競」は、線の間隔が詰まりやすい文字です。濁点と半濁点の「ば・ぱ」「び・ぴ」、小書きの「っ・ゃ・ゅ・ょ」も見比べてください。にじみがあれば、どこかで拡大や縮小が起きています。",
        @"ホイールを回すか、この面をつかんで上下に動かすと、文章が滑らかに移動します。上のボタンを押すと回数が増えます。操作はこのアプリの中だけで処理され、ほかのアプリには届きません。",
        @"元の画面は横1440、縦1976ピクセルです。出力では右へ90度回し、一つの点を一つの点へ写します。四隅の色が欠けず、外周の線が途切れなければ、切り取りも引き伸ばしもありません。",
        @"出力の左右には292ピクセルずつ余白があります。左の色の並びは受信側が信号を見分けるための目印で、右には停止ボタンと状態を置いています。目印が示すのは、これがデモの信号だということだけです。",
        @"停止ボタン、Escキー、時間切れのどれでも終わります。映像が途切れたり、大きさが想定と違ったりした場合も、表示を閉じてから仮想画面を片付けます。"];
    for (NSUInteger i = 0; i < t.count; i++) {
        [self add:[NSString stringWithFormat:@"%lu. %@", i + 1, t[i]] font:h color:0x1B3A5C lead:34 gap:4 code:NO];
        [self add:p[i] font:b color:0x22252A lead:28 gap:8 code:NO];
        [self add:[@"12pt: " stringByAppendingString:p[i]] font:s color:0x5A6068 lead:20 gap:12 code:NO];
        for (NSString *c in @[@"// 等幅 0O 1lI| {}[]() <= != => \"'` ,.;:", @"int x = 292 + 1975 - v;   // 右90度回転", @"int y = u;                // 等倍、補間なし"])
            [self add:c font:m color:0x0B5D4B lead:21 gap:0 code:YES];
        _height += 22;
    }
    for (int i = 1; i <= 80; i++)
        [self add:[NSString stringWithFormat:@"%04d  u=%04d  v=%04d  あいう漢字カナ  ABCxyz  %@", i, (i * 37) % VPW, (i * 53) % VPH, i % 5 ? @"·" : @"━━━━"] font:m color:0x22252A lead:21 gap:0 code:i & 1];
    _height += 16;
}
- (double)maxPos { return MAX(0, _height - kRead.size.height); }
- (double)clamp:(double)p { return MAX(0, MIN(self.maxPos, p)); }
- (void)down:(CGPoint)px at:(double)t {
    _down = YES; _moved = NO; _start = px; _startPos = _pos; _vel = 0; _lastT = t; _pointer = px; _hasPointer = _dirty = YES;
}
- (void)drag:(CGPoint)px at:(double)t {
    if (!_down) return;
    if (!_moved && hypot(px.x - _start.x, px.y - _start.y) > 12) _moved = YES;
    if (_moved && CGRectContainsPoint(kRead, CGPointMake(_start.x / 2, _start.y / 2))) {
        double n = [self clamp:_startPos - (px.y - _start.y) / 2], dt = MAX(t - _lastT, 0.001);
        _vel = 0.6 * _vel + 0.4 * (n - _pos) / dt; _pos = _target = n;
    }
    _lastT = t; _pointer = px; _dirty = YES;
}
- (void)up:(CGPoint)px at:(double)t {
    if (!_down) return;
    _down = NO; _pointer = px; _dirty = YES;
    if (_moved) { if (t - _lastT < 0.08) _target = [self clamp:_pos + MAX(-1500, MIN(1500, _vel * 0.25))]; return; }
    CGPoint p = {px.x / 2, px.y / 2};
    if (CGRectContainsPoint(kBtn[0], p)) _count++;
    else if (CGRectContainsPoint(kBtn[1], p)) { _autoScroll = !_autoScroll; _target = _pos; }
    else if (CGRectContainsPoint(kBtn[2], p)) { _autoScroll = NO; _target = 0; }
}
- (void)wheel:(double)dy { _target = [self clamp:_target - dy]; _dirty = YES; }
- (void)step:(double)dt {
    dt = MAX(0, MIN(dt, 0.1));
    if (_autoScroll && !_down) { _target += 90 * dt; if (_target >= self.maxPos) _pos = _target = 0; _dirty = YES; }
    if (_pos == _target) return;
    double d = _target - _pos;
    _pos = fabs(d) < 0.25 ? _target : _pos + d * (1 - exp(-dt * 18));
    _dirty = YES;
}
- (void)draw { // 上下反転済み・pt単位の現在コンテキストへ描く
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    [C(0xF7F5EF) setFill]; NSRectFill(NSMakeRect(0, 0, 720, 988));
    [C(0x14283D) setFill]; NSRectFill(NSMakeRect(0, 0, 720, 76));
    VPText(@"縦画面デモ", 24, 12, [NSFont boldSystemFontOfSize:24], NSColor.whiteColor);
    VPText([NSString stringWithFormat:@"MiniKVM Portrait Lab   1440×1976   %@   稼働 %ld 秒", _mode ?: @"見本", (long)_beat], 24, 47, [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular], C(0xB9C8D8));
    [(_mock ? C(0xD9730D) : C(0x1E8E4E)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(508, 20, 188, 36) xRadius:8 yRadius:8] fill];
    NSString *tag = _mock ? @"見本 MOCK" : @"仮想画面 LIVE"; NSFont *tf = [NSFont boldSystemFontOfSize:16];
    VPText(tag, round(602 - [tag sizeWithAttributes:@{NSFontAttributeName: tf}].width / 2), 28, tf, NSColor.whiteColor);
    NSArray *b = @[[NSString stringWithFormat:@"押した回数  %ld", (long)_count], _autoScroll ? @"自動スクロール 停止" : @"自動スクロール 開始", @"先頭へ戻る"];
    for (int i = 0; i < 3; i++) {
        BOOL hot = _down && !_moved && CGRectContainsPoint(kBtn[i], CGPointMake(_pointer.x / 2, _pointer.y / 2));
        [(hot ? C(0x123F6B) : i == 1 && _autoScroll ? C(0x1E8E4E) : C(0x2566A8)) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:kBtn[i] xRadius:10 yRadius:10] fill];
        NSFont *f = [NSFont boldSystemFontOfSize:17];
        CGFloat w = [b[i] sizeWithAttributes:@{NSFontAttributeName: f}].width;
        VPText(b[i], round(CGRectGetMidX(kBtn[i]) - w / 2), kBtn[i].origin.y + 15, f, NSColor.whiteColor);
    }
    NSArray *n = @[@"縦線 1px", @"横線 1px", @"市松 1px", @"市松 2px"];
    CGContextSaveGState(c); CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    for (int i = 0; i < 4; i++) CGContextDrawImage(c, CGRectMake(24 + i * 172, 152, 156, 64), _pat[i]);
    CGContextRestoreGState(c);
    for (int i = 0; i < 4; i++) VPText(n[i], 24 + i * 172, 220, [NSFont systemFontOfSize:12], C(0x444A52));
    // 読み物: 行はキャッシュ済み、見える行だけ描く
    CGContextSaveGState(c); CGContextClipToRect(c, kRead);
    [NSColor.whiteColor setFill]; NSRectFill(kRead);
    double off = kRead.origin.y - round(_pos * 2) / 2;
    CGContextSetTextMatrix(c, CGAffineTransformMakeScale(1, -1));
    for (VPLine *l in _lines) {
        double y = l->y + off;
        if (y + l->h < kRead.origin.y || y > CGRectGetMaxY(kRead)) continue;
        if (l->code) { [C(0xEEF3F1) setFill]; NSRectFill(NSMakeRect(kRead.origin.x + 12, y, kRead.size.width - 36, l->h)); }
        CGContextSetTextPosition(c, kRead.origin.x + 20, y + round(l->h * 0.72));
        CTLineDraw(l->line, c);
    }
    double th = MAX(40, kRead.size.height * kRead.size.height / _height), ty = kRead.origin.y + (kRead.size.height - th) * (self.maxPos > 0 ? _pos / self.maxPos : 0);
    [C(0x9AA7B4) setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(CGRectGetMaxX(kRead) - 10, ty, 6, th) xRadius:3 yRadius:3] fill];
    CGContextRestoreGState(c);
    NSString *ptr = _hasPointer ? [NSString stringWithFormat:@"u=%.0f v=%.0f", _pointer.x, _pointer.y] : @"なし";
    VPText([NSString stringWithFormat:@"最後の操作 %@    位置 %.0f%%    このアプリ内だけで動作", ptr, self.maxPos > 0 ? _pos / self.maxPos * 100 : 0], 24, 954, [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular], C(0x444A52));
    if (_hasPointer) { [C(0xD0342C) setStroke]; NSBezierPath *o = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(_pointer.x / 2 - 9, _pointer.y / 2 - 9, 18, 18)]; o.lineWidth = 2; [o stroke]; }
    // 外周1pxと四隅8pt: 切り取り・伸縮の確認用
    CGContextSetShouldAntialias(c, false);
    [C(0xE0007A) setFill];
    NSRectFill(NSMakeRect(0, 0, 720, .5)); NSRectFill(NSMakeRect(0, 987.5, 720, .5)); NSRectFill(NSMakeRect(0, 0, .5, 988)); NSRectFill(NSMakeRect(719.5, 0, .5, 988));
    [C(0xFF0000) setFill]; NSRectFill(NSMakeRect(0, 0, 8, 8)); [C(0x00FF00) setFill]; NSRectFill(NSMakeRect(712, 0, 8, 8));
    [C(0x0000FF) setFill]; NSRectFill(NSMakeRect(0, 980, 8, 8)); [C(0xFFFF00) setFill]; NSRectFill(NSMakeRect(712, 980, 8, 8));
    CGContextSetShouldAntialias(c, true);
    _dirty = NO;
}
- (CGImageRef)newImage CF_RETURNS_RETAINED {
    CGContextRef c = CGBitmapContextCreate(NULL, VPW, VPH, 8, VPW * 4, VPSRGB(), kBGRA);
    if (!c) return NULL;
    CGContextTranslateCTM(c, 0, VPH); CGContextScaleCTM(c, 2, -2);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
    [self draw];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef i = CGBitmapContextCreateImage(c); CGContextRelease(c);
    return i;
}
@end

#pragma mark - ウィンドウとビュー
@interface VPWindow : NSWindow @end
@implementation VPWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (NSRect)constrainFrameRect:(NSRect)r toScreen:(NSScreen *)s { return self.styleMask & NSWindowStyleMaskTitled ? [super constrainFrameRect:r toScreen:s] : r; }
@end
static VPWindow *VPBorderless(NSRect frame) {
    VPWindow *w = [[VPWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO; w.opaque = YES; w.hasShadow = NO; w.animationBehavior = NSWindowAnimationBehaviorNone;
    w.level = NSMainMenuWindowLevel + 1; w.backgroundColor = C(0x0B0D10);
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
    [w setFrame:frame display:NO];
    return w;
}
@interface VPFlip : NSView @end
@implementation VPFlip
- (BOOL)isFlipped { return YES; }
@end
@interface VPDemoView : VPFlip
@property (nonatomic) VPModel *model;
@end
@implementation VPDemoView
- (BOOL)isOpaque { return YES; }
- (void)drawRect:(NSRect)r { [self.model draw]; }
- (void)mouseDown:(NSEvent *)e {} // 仮想画面側への直接クリックは背後へ流さない
- (void)scrollWheel:(NSEvent *)e {}
@end
// 出力面。受けた操作は座標変換して自アプリのモデルへだけ渡す。
@interface VPOutputView : VPFlip
@property (nonatomic) VPModel *model;
@property (nonatomic) BOOL transport;
@end
@implementation VPOutputView { BOOL _tracking; }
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
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)pointer:(int)phase at:(CGPoint)p time:(double)t {
    CGPoint uv; BOOL in = VPHit(self.bounds.size, self.transport, p, &uv);
    if (phase == 0) { _tracking = in; if (in) [self.model down:uv at:t]; return in; }
    if (!_tracking) return NO;
    if (phase == 1) [self.model drag:uv at:t]; else { [self.model up:uv at:t]; _tracking = NO; }
    return YES;
}
- (void)mouseDown:(NSEvent *)e { [self pointer:0 at:[self convertPoint:e.locationInWindow fromView:nil] time:e.timestamp]; }
- (void)mouseDragged:(NSEvent *)e { [self pointer:1 at:[self convertPoint:e.locationInWindow fromView:nil] time:e.timestamp]; }
- (void)mouseUp:(NSEvent *)e { [self pointer:2 at:[self convertPoint:e.locationInWindow fromView:nil] time:e.timestamp]; }
- (void)scrollWheel:(NSEvent *)e {
    CGPoint uv;
    if (!VPHit(self.bounds.size, self.transport, [self convertPoint:e.locationInWindow fromView:nil], &uv)) return;
    [self.model wheel:VPWheel(e.scrollingDeltaX, e.scrollingDeltaY, self.transport) * (e.hasPreciseScrollingDeltas ? 1 : 40)];
}
@end

#pragma mark - セッション (開始・監視・停止)
typedef NS_ENUM(NSInteger, VPState) { VPStopped, VPStarting, VPLive, VPMock };
@interface VPSession : NSObject
@property (nonatomic, readonly) VPState state;
@property (nonatomic, readonly) VPModel *model;
@property (nonatomic, readonly) NSWindow *demo;
@property (nonatomic, readonly) NSString *message;
@property (nonatomic, readonly) CGSize sourceSize;
@property (nonatomic, readonly) double inFPS, outFPS, remaining;
@property (nonatomic, readonly) CGDirectDisplayID virtualID;
@property (nonatomic, readonly) BOOL oneX, cleaning;      // 1倍の代替表示中 / 停止後の片付けを確認中
@property (nonatomic, readonly) NSString *scaleText;      // 実際の表示方式
@property (nonatomic, readonly) NSString *residue;        // 停止後も残っている仮想画面の説明。無ければ nil
@property (nonatomic) double residueDelay;
@property (nonatomic) double limit;
@property (nonatomic) BOOL transport;
@property (nonatomic) NSColorSpace *outSpace;
@property (nonatomic, copy) void (^onImage)(CGImageRef);
@property (nonatomic, copy) void (^onChange)(void);
@property (nonatomic, copy) void (^onStop)(void); // 出力窓を先に閉じる
@end
@implementation VPSession {
    VPDisplay *_engine; NSUInteger _gen, _in, _out; BOOL _busy; CGImageRef _last, _next;
    dispatch_queue_t _q; CADisplayLink *_link; NSTimer *_timer; id _activity;
    double _t0, _deadline, _lastFrame, _lastTick, _lastSec; NSUInteger _watch;
}
- (instancetype)init {
    if ((self = [super init])) { _limit = 180; _residueDelay = 3; _message = @"「見本で試す」を押すと、縦画面の見本が開きます。Macの画面設定は変わりません。"; _q = dispatch_queue_create("vp.render", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0)); }
    return self;
}
- (void)changed { if (_onChange) _onChange(); }
- (NSUInteger)begin:(VPState)s message:(NSString *)m {
    double now = CACurrentMediaTime();
    _state = s; _message = m; _model = [VPModel new]; _model.mock = s == VPMock;
    _t0 = _lastFrame = _lastTick = _lastSec = now; _deadline = now + _limit; _remaining = _limit;
    _in = _out = 0; _inFPS = _outFPS = 0; _sourceSize = CGSizeZero;
    if (!gHeadless) {
        _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical reason:@"縦画面デモ"];
        _link = [NSScreen.screens.firstObject displayLinkWithTarget:self selector:@selector(linkTick:)];
        _link.preferredFrameRateRange = CAFrameRateRangeMake(60, 60, 60);
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        [self startTimer];
    }
    return ++_gen;
}
- (void)startTimer { // 時間切れ・ロック・無着信の監視
    __weak typeof(self) w = self;
    _timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [w second:CACurrentMediaTime()]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)startMock {
    if (_state != VPStopped) return;
    [self begin:VPMock message:@"見本を表示中です。Macの画面設定は変えていません。"];
    _model.mode = @"見本";
    [self tick:0]; [self changed];
}
- (void)startLive {
    if (_state != VPStopped) return;
    NSString *b = VPLiveBlocker(); // 確認画面の間にロックされた場合もここで止まる
    if (b) { _message = [b stringByAppendingString:@"仮想画面は作成していません。見本は使えます。"]; [self changed]; return; }
    NSUInteger g = [self begin:VPStarting message:@"仮想画面を準備しています…"];
    _watch++; _cleaning = NO; _residue = nil;
    _engine = [VPDisplay new];
    if ([_engine respondsToSelector:@selector(setAllowsOneXFallback:)]) _engine.allowsOneXFallback = YES;
    [self changed];
    __weak typeof(self) w = self;
    [_engine start:^(NSScreen *s, NSError *e) {
        VPSession *S = w; if (!S || S->_gen != g || S->_demo) return;
        if (!s || e) { [S fail:e.localizedDescription ?: @"仮想画面を作成できませんでした。"]; return; }
        NSString *env = gEnv(); if (env) { [S fail:env]; return; }
        VPDisplay *E = S->_engine;
        S->_oneX = [E respondsToSelector:@selector(usingOneXFallback)] && E.usingOneXFallback;
        double k = S->_oneX ? 1 : 2; // 1倍を認めるのはエンジンが代替表示と申告した時だけ
        if (!CGSizeEqualToSize(s.frame.size, CGSizeMake(VPW / k, VPH / k)) || s.backingScaleFactor != k) {
            [S fail:[NSString stringWithFormat:@"仮想画面が想定と違います（%.0f×%.0f @%.0fx）。", s.frame.size.width, s.frame.size.height, s.backingScaleFactor]]; return;
        }
        S->_scaleText = [E respondsToSelector:@selector(scaleLabel)] ? E.scaleLabel : @"720×988（2倍 HiDPI）";
        S->_model.mode = S->_oneX ? @"1倍・HiDPIではない" : @"2倍 HiDPI";
        S->_virtualID = [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        VPWindow *d = VPBorderless(s.frame); d.title = @"縦画面デモ";
        VPDemoView *v = [[VPDemoView alloc] initWithFrame:NSMakeRect(0, 0, s.frame.size.width, s.frame.size.height)]; v.model = S->_model;
        d.contentView = v; S->_demo = d; S->_lastFrame = CACurrentMediaTime();
        // 1倍でも中身は 720x988 単位のまま配置し、1440x1976 の実画素へ描く
        if ([E respondsToSelector:@selector(prepareContentView:)]) [E prepareContentView:v];
        if (!NSEqualSizes(v.bounds.size, NSMakeSize(VPW / 2, VPH / 2))) { [S fail:@"デモ画面を720×988で配置できませんでした。"]; return; }
        if (!gHeadless) { [d orderFrontRegardless]; [d displayIfNeeded]; [CATransaction flush]; }
        S->_message = @"映像の到着を待っています…"; [S changed];
        [S->_engine beginCaptureOfWindow:d frame:^(CGImageRef i) {
            VPSession *T = w; if (T && T->_gen == g && T->_engine) [T accept:i];
        } error:^(NSError *x) {
            VPSession *T = w; if (T && T->_gen == g) [T fail:x.localizedDescription ?: @"映像の取得に失敗しました。"];
        }];
    }];
}
- (void)accept:(CGImageRef)i {
    if (_state == VPStopped || !i) return;
    _sourceSize = CGSizeMake(CGImageGetWidth(i), CGImageGetHeight(i));
    if (_sourceSize.width != VPW || _sourceSize.height != VPH) {
        [self fail:[NSString stringWithFormat:@"映像の大きさが想定と違います（%.0f×%.0f）。", _sourceSize.width, _sourceSize.height]]; return;
    }
    _in++; _lastFrame = CACurrentMediaTime();
    CGImageRetain(i); CGImageRelease(_last); _last = i;
    if (_state == VPStarting) { _state = VPLive; _message = [@"仮想画面の映像を表示中です。" stringByAppendingString:_scaleText ?: @""]; [self changed]; }
    [self queue];
}
- (void)queue { if (!_last) return; CGImageRetain(_last); CGImageRelease(_next); _next = _last; [self pump]; }
- (void)present:(CGImageRef)i { if (i && _onImage) { _onImage(i); _out++; } }
- (void)pump { // 最新の1枚だけを処理し、遅れた分は捨てる
    if (!_next || _busy) return;
    CGImageRef i = _next; _next = NULL;
    if (!_transport) { [self present:i]; CGImageRelease(i); return; }
    _busy = YES; NSUInteger g = _gen; NSColorSpace *cs = _outSpace;
    dispatch_async(_q, ^{
        CGImageRef r = VPComposeImage(i, cs.CGColorSpace); CGImageRelease(i);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (g == self->_gen && self->_transport) { if (r) [self present:r]; else [self fail:@"出力画像を作れませんでした。"]; }
            CGImageRelease(r); [self pump];
        });
    });
}
- (void)setTransport:(BOOL)t { _transport = t; [self queue]; }
- (void)linkTick:(CADisplayLink *)l { double n = CACurrentMediaTime(), d = n - _lastTick; _lastTick = n; [self tick:d]; }
- (void)tick:(double)dt {
    if (_state == VPStopped) return;
    [_model step:dt];
    if (!_model.dirty) return;
    if (_state == VPMock) { CGImageRef i = [_model newImage]; if (i) { [self accept:i]; CGImageRelease(i); } else [self fail:@"見本の画像を作れませんでした。"]; }
    else { _demo.contentView.needsDisplay = YES; _model.dirty = NO; }
}
- (void)second:(double)now {
    if (_state == VPStopped) return;
    double d = MAX(0.001, now - _lastSec); _lastSec = now;
    _inFPS = _in / d; _outFPS = _out / d; _in = _out = 0;
    _remaining = MAX(0, _deadline - now);
    if (_remaining <= 0) { [self stop:@"時間切れのため自動停止しました。"]; return; }
    if (_engine) { NSString *b = gEnv(); if (b) { [self stop:[b stringByAppendingString:@"安全のため仮想画面を停止しました。"]]; return; } }
    if (_state == VPStarting && now - _t0 > 20) { [self fail:@"開始が20秒以内に終わりませんでした。"]; return; }
    // 稼働秒の表示が毎秒変わるため、5秒無着信なら異常とみなす
    if (_state == VPLive && now - _lastFrame > 5) { [self fail:@"映像が5秒以上届いていません。"]; return; }
    _model.beat = (NSInteger)(now - _t0); _model.dirty = YES;
    [self changed];
}
- (void)setLimit:(double)l { _limit = l; if (_state != VPStopped) { _deadline = _t0 + l; [self second:CACurrentMediaTime()]; } }
- (void)fail:(NSString *)m { [self stop:[NSString stringWithFormat:@"エラーのため停止しました: %@%@", m, _engine ? @"見本は使えます。" : @""]]; }
// 停止後に仮想画面が残っていないかを読み取りだけで確かめる。残っていれば消えるまで見守り、隠さず知らせる。
- (void)watchResidueAfter:(double)sec {
    NSUInteger k = ++_watch; __weak typeof(self) w = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        VPSession *S = w; if (S && S->_watch == k) [S checkResidue];
    });
}
- (void)checkResidue {
    if (_engine) return;
    NSArray *a = gLab(); _cleaning = NO;
    if (a.count) {
        NSString *ids = [a componentsJoinedByString:@", "];
        if (!_residue) NSLog(@"[PortraitLab] virtual display still online after stop: %@", ids);
        _residue = [NSString stringWithFormat:@"仮想画面（ID %@）が残っています。作業を保存してログアウトすると消える見込みです。見本は使えます。", ids];
        [self watchResidueAfter:5];
    } else _residue = nil;
    [self changed];
}
- (void)stop:(NSString *)m {
    if (_state == VPStopped) return;
    _state = VPStopped; _gen++; _message = m;
    [_link invalidate]; _link = nil; [_timer invalidate]; _timer = nil;
    if (_onStop) _onStop();
    [_demo orderOut:nil]; [_demo close]; _demo = nil;
    VPDisplay *e = _engine; _engine = nil; [e stop];
    if (e) { _cleaning = YES; [self watchResidueAfter:_residueDelay]; }
    CGImageRelease(_last); CGImageRelease(_next); _last = _next = NULL; _transport = NO; _virtualID = 0; _oneX = NO; _scaleText = nil;
    _inFPS = _outFPS = _remaining = 0;
    if (_activity) { [NSProcessInfo.processInfo endActivity:_activity]; _activity = nil; }
    [self changed];
}
@end

#pragma mark - 操作パネル
@interface VPController : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic) VPSession *session;
@property (nonatomic) NSWindow *panel, *output;
@property (nonatomic) VPOutputView *surface;
@property (nonatomic) NSInteger kind; // 0 縦プレビュー, 1 転送形式の確認窓, 2 QHD全画面
@property (nonatomic) NSButton *exitButton;
@property (nonatomic) NSTextField *leftLabel, *rightLabel;
@property (nonatomic, readonly) NSButton *mockButton, *liveButton;
@property (nonatomic, copy) BOOL (^confirm)(void); // 実験の警告。YES の時だけ仮想画面を作る
@property (nonatomic, copy) void (^onQuit)(void);
@end
static NSTextField *VPLabel(NSString *s, CGFloat size, BOOL bold) {
    NSTextField *l = [NSTextField wrappingLabelWithString:s]; l.selectable = NO;
    l.font = bold ? [NSFont boldSystemFontOfSize:size] : [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular];
    return l;
}
@implementation VPController {
    NSTextField *_badge, *_msg, *_fIn, *_fSrc, *_fOut, *_fLeft, *_fPerm, *_fVirtual;
    NSButton *_bLive, *_bMock, *_bStop; NSSegmentedControl *_seg; NSPopUpButton *_screens, *_limits; id _keys; NSMutableArray *_signals;
    NSAlert *_alert; BOOL _quitting;
}
- (NSButton *)mockButton { return _bMock; }
- (NSButton *)liveButton { return _bLive; }
- (NSButton *)button:(NSString *)t action:(SEL)a { NSButton *b = [NSButton buttonWithTitle:t target:self action:a]; b.controlSize = NSControlSizeLarge; return b; }
- (instancetype)init {
    if ((self = [super init])) {
        _session = [VPSession new]; __weak typeof(self) w = self;
        _session.onChange = ^{ [w finishQuit]; [w refresh]; };
        _confirm = ^BOOL { return [w askExperiment]; };
        _onQuit = ^{ [NSApp terminate:nil]; };
        _session.onStop = ^{ [w closeOutput]; };
        _session.onImage = ^(CGImageRef i) { VPController *s = w; [s.surface show:i exact:s.kind == 2]; };
        [self buildPanel];
    }
    return self;
}
- (void)buildPanel {
    _badge = VPLabel(@"", 20, YES); _msg = VPLabel(@"", 13, NO); _msg.preferredMaxLayoutWidth = 408;
    _fIn = VPLabel(@"", 13, NO); _fSrc = VPLabel(@"", 13, NO); _fOut = VPLabel(@"", 13, NO); _fLeft = VPLabel(@"", 13, NO); _fPerm = VPLabel(@"", 13, NO); _fVirtual = VPLabel(@"", 13, NO);
    for (NSTextField *f in @[_fIn, _fSrc, _fOut, _fLeft, _fPerm, _fVirtual]) f.preferredMaxLayoutWidth = 332;
    _bMock = [self button:@"見本で試す" action:@selector(mock:)]; _bMock.keyEquivalent = @"\r"; _bMock.bezelColor = NSColor.controlAccentColor; // 既定は画面構成に触れない経路
    _bStop = [self button:@"停止 (Esc)" action:@selector(stop:)];
    _bLive = [self button:@"実験: 仮想画面を作る…" action:@selector(live:)]; _bLive.controlSize = NSControlSizeRegular;
    NSTextField *how = VPLabel(@"KVMで見る時は、見本を開いてから「表示先」でKVMにつないだ2560×1440の画面を選び、「QHD全画面」を押します。", 12, NO);
    NSTextField *risk = VPLabel(@"普段は使いません。Macの画面構成が一時的に変わり、終了後も仮想画面が残ってログアウトが必要になる場合があります。", 12, NO);
    for (NSTextField *f in @[how, risk]) { f.preferredMaxLayoutWidth = 408; f.textColor = NSColor.secondaryLabelColor; }
    NSBox *line = [NSBox new]; line.boxType = NSBoxSeparator; [line.widthAnchor constraintEqualToConstant:408].active = YES;
    _seg = [NSSegmentedControl segmentedControlWithLabels:@[@"縦プレビュー", @"転送形式", @"QHD全画面"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(pickKind:)];
    _seg.selectedSegment = 0;
    _screens = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; _screens.target = self; _screens.action = @selector(pickScreen:);
    _limits = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; _limits.target = self; _limits.action = @selector(pickLimit:);
    for (NSNumber *m in @[@1, @3, @10]) { [_limits addItemWithTitle:[NSString stringWithFormat:@"%@分", m]]; _limits.lastItem.tag = m.integerValue * 60; }
    [_limits selectItemWithTag:180];
    NSStackView *run = [NSStackView stackViewWithViews:@[_bMock, _bStop]];
    NSGridView *g = [NSGridView gridViewWithViews:@[
        @[VPLabel(@"入力", 13, YES), _fIn], @[VPLabel(@"映像", 13, YES), _fSrc], @[VPLabel(@"出力", 13, YES), _fOut], @[VPLabel(@"残り時間", 13, YES), _fLeft],
        @[VPLabel(@"仮想画面", 13, YES), _fVirtual], @[VPLabel(@"画面収録", 13, YES), _fPerm],
        @[VPLabel(@"表示先", 13, YES), _screens], @[VPLabel(@"表示形式", 13, YES), _seg], @[VPLabel(@"自動停止", 13, YES), _limits]]];
    g.rowSpacing = 6; g.columnSpacing = 12; [g columnAtIndex:0].width = 64; [g columnAtIndex:1].width = 332;
    NSStackView *v = [NSStackView stackViewWithViews:@[_badge, _msg, run, how, g, line, _bLive, risk, [self button:@"アプリを終了" action:@selector(quit:)]]];
    v.orientation = NSUserInterfaceLayoutOrientationVertical; v.alignment = NSLayoutAttributeLeading; v.spacing = 11; v.edgeInsets = NSEdgeInsetsMake(18, 18, 18, 18);
    _panel = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 444, 460) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:YES];
    _panel.title = @"MiniKVM Portrait Lab"; _panel.releasedWhenClosed = NO; _panel.delegate = self; _panel.contentView = v;
    [_panel setContentSize:NSMakeSize(444, 440)]; [self reloadScreens]; [self refresh];
}
- (void)fitPanel { // 長い説明や警告が出ても切れないよう、必要な分だけ下へ広げる
    double h = _panel.contentView.fittingSize.height, now = [_panel contentRectForFrameRect:_panel.frame].size.height;
    if (h <= now) return;
    NSPoint top = {NSMinX(_panel.frame), NSMaxY(_panel.frame)};
    [_panel setContentSize:NSMakeSize(444, ceil(h))]; [_panel setFrameTopLeftPoint:top];
}
#pragma mark 画面の選択
- (CGDirectDisplayID)idOf:(NSScreen *)s { return [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; }
- (BOOL)isVirtual:(NSScreen *)s { return ([self idOf:s] == _session.virtualID && _session.virtualID) || VPIsLabDisplay([self idOf:s]); }
- (CGSize)pixels:(NSScreen *)s {
    CGDisplayModeRef m = CGDisplayCopyDisplayMode([self idOf:s]); if (!m) return CGSizeZero;
    CGSize z = {CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m)}; CGDisplayModeRelease(m); return z;
}
- (BOOL)qualifies:(NSScreen *)s {
    if (!s) return NO;
    CGSize p = [self pixels:s];
    return VPQualifies(p.width, p.height, s.backingScaleFactor, s.frame.size, CGDisplayRotation([self idOf:s]), [self isVirtual:s]);
}
- (NSScreen *)selectedScreen {
    NSNumber *n = _screens.selectedItem.representedObject;
    if (n) for (NSScreen *s in NSScreen.screens) if ([self idOf:s] == n.unsignedIntValue) return s;
    return nil;
}
- (void)reloadScreens {
    NSNumber *old = _screens.selectedItem.representedObject;
    [_screens removeAllItems]; [_screens addItemWithTitle:@"画面を選んでください"];
    for (NSScreen *s in NSScreen.screens) {
        if ([self isVirtual:s]) continue;
        CGSize p = [self pixels:s];
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"%@ %.0f×%.0f @%.0fx%@", s.localizedName, p.width, p.height, s.backingScaleFactor, [self qualifies:s] ? @"（QHD可）" : @""] action:nil keyEquivalent:@""];
        i.representedObject = @([self idOf:s]); [_screens.menu addItem:i];
        if ([old isEqual:i.representedObject]) [_screens selectItem:i];
    }
}
- (void)screensChanged:(NSNotification *)n {
    [self reloadScreens];
    if (_kind == 2 && _output && !([self qualifies:self.selectedScreen] && NSEqualRects(_output.frame, self.selectedScreen.frame))) { [_session stop:@"表示先の画面が変わったため停止しました。"]; return; }
    if (_session.state == VPLive && _session.virtualID) {
        BOOL found = NO; for (NSScreen *s in NSScreen.screens) found |= [self idOf:s] == _session.virtualID;
        if (!found) { [_session stop:@"仮想画面がなくなったため停止しました。"]; return; }
    }
    [self refresh];
}
#pragma mark 出力窓
- (NSView *)transportViewWithSize:(NSSize)z overlay:(BOOL)overlay {
    VPFlip *c = [[VPFlip alloc] initWithFrame:NSMakeRect(0, 0, z.width, z.height)];
    _surface = [[VPOutputView alloc] initWithFrame:c.bounds]; _surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _surface.model = _session.model; [c addSubview:_surface];
    if (!overlay) return c;
    // 操作と文字は余白の中だけに置き、マーカー(x96-159, y512-895)と映像(x292-2267)を避ける
    _exitButton = [self button:@"停止して閉じる (Esc)" action:@selector(stop:)];
    _exitButton.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _exitButton.frame = NSMakeRect(2292, 40, 244, 48); [c addSubview:_exitButton];
    _rightLabel = VPLabel(@"", 16, NO); _rightLabel.textColor = C(0xD5DCE4); _rightLabel.frame = NSMakeRect(2292, 112, 244, 320); [c addSubview:_rightLabel];
    _leftLabel = VPLabel(@"MiniKVM Portrait Lab\n\n映像は右へ90度回転しています。\n\n下の色の並びは受信確認用のデモ信号です。", 16, NO);
    _leftLabel.textColor = C(0xD5DCE4); _leftLabel.frame = NSMakeRect(24, 40, 244, 260); [c addSubview:_leftLabel];
    return c;
}
- (BOOL)openOutput:(NSInteger)k {
    NSScreen *s = self.selectedScreen;
    if (k == 2 && ![self qualifies:s]) return NO;
    [self closeOutput]; _kind = k;
    if (k == 2) {
        _output = VPBorderless(s.frame); _output.contentView = [self transportViewWithSize:s.frame.size overlay:YES];
    } else {
        NSRect vis = (s ?: _panel.screen ?: NSScreen.mainScreen).visibleFrame; double a = k ? (double)VOW / VOH : (double)VPW / VPH;
        double h = MIN(vis.size.height * 0.85, VPH / 2), w = h * a;
        if (w > vis.size.width * 0.8) { w = vis.size.width * 0.8; h = w / a; }
        _output = [[VPWindow alloc] initWithContentRect:VPPlace(vis, _panel.frame, NSMakeSize(w, h)) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        _output.releasedWhenClosed = NO; _output.contentAspectRatio = k ? NSMakeSize(VOW, VOH) : NSMakeSize(VPW, VPH);
        _output.contentMinSize = k ? NSMakeSize(480, 270) : NSMakeSize(270, 370.5);
        _output.contentView = [self transportViewWithSize:NSMakeSize(w, h) overlay:NO];
    }
    _output.delegate = self; _surface.transport = k > 0; _surface.layer.contentsScale = _output.backingScaleFactor;
    if (k > 0) { CGImageRef b = VPComposeImage(NULL, _output.colorSpace.CGColorSpace); [_surface show:b exact:k == 2]; CGImageRelease(b); }
    _session.outSpace = _output.colorSpace; _session.transport = k > 0;
    if (!gHeadless) { [_output makeKeyAndOrderFront:nil]; [_output makeFirstResponder:_surface]; if (k != 2) [_panel orderFront:nil]; }
    NSSize z = [_surface convertSizeToBacking:_surface.bounds.size];
    if (k == 2 && (fabs(z.width) != VOW || fabs(z.height) != VOH)) { [_session stop:@"等倍で表示できないため停止しました。"]; return NO; }
    return YES;
}
- (void)closeOutput {
    _output.delegate = nil; [_output orderOut:nil]; [_output close]; _output = nil; _surface = nil; _exitButton = nil; _leftLabel = _rightLabel = nil; _kind = 0;
}
#pragma mark 操作
- (NSAlert *)experimentAlert { // Return も Esc も「キャンセル」。続行は明示的なクリックだけ
    NSAlert *a = [NSAlert new]; a.alertStyle = NSAlertStyleCritical; a.messageText = @"仮想画面の実験を始めますか？";
    a.informativeText = @"Macに仮想の画面が1枚追加され、窓の位置などが変わることがあります。\n\n"
        @"実機のmacOS 14.5では、終了後も仮想画面が残った例があります。その場合はログアウトが必要になることがあります。先に作業中の書類を保存してください。\n\n"
        @"取得するのはこのアプリのデモ窓だけです。既存の画面の解像度は変更しません。時間切れ、Esc、画面ロックで停止します。\n\n"
        @"見た目を確かめるだけなら「見本で試す」で足ります。";
    [a addButtonWithTitle:@"キャンセル"].keyEquivalent = @"\r";
    NSButton *go = [a addButtonWithTitle:@"理解して実験を始める"]; go.keyEquivalent = @""; go.hasDestructiveAction = YES;
    return a;
}
- (BOOL)askExperiment {
    if (gHeadless || _alert) return NO;
    _alert = [self experimentAlert]; NSModalResponse r = [_alert runModal];
    [_alert.window orderOut:nil]; _alert = nil;
    return r == NSAlertSecondButtonReturn;
}
- (void)live:(id)x {
    if (_session.state != VPStopped) return;
    // 作れない状態なら警告を出すまでもなく断る。理由は startLive がパネルへ出す。
    if (!VPLiveBlocker() && !_confirm()) return;
    _quitting = NO; [_session startLive]; if (_session.state != VPStopped) [self openOutput:0];
    [self refresh];
}
- (void)mock:(id)x { _quitting = NO; [_session startMock]; if (_session.state != VPStopped) [self openOutput:0]; [self refresh]; }
- (void)stop:(id)x { [_session stop:@"停止しました。"]; }
// 仮想画面を使った後は、消えたことを確かめてから終わる。残っていれば終了せずに知らせ、もう一度押せば終わる。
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
- (NSEvent *)handleKey:(NSEvent *)e {
    if (e.keyCode != 53) return e;
    if (_alert) { [NSApp stopModalWithCode:NSAlertFirstButtonReturn]; return nil; }
    if (_session.state == VPStopped) return e;
    [self stop:nil]; return nil;
}
- (void)pickKind:(id)x { if (_session.state != VPStopped) [self openOutput:_seg.selectedSegment]; [self refresh]; }
- (void)pickScreen:(id)x { if (_session.state != VPStopped) [self openOutput:_kind == 2 ? 0 : _kind]; [self refresh]; } // 全画面へは自動で移らない
- (void)pickLimit:(id)x { _session.limit = _limits.selectedItem.tag; [self refresh]; }
- (NSString *)outputText {
    if (!_surface) return @"なし";
    NSSize z = [_surface convertSizeToBacking:_surface.bounds.size]; double w = fabs(z.width), h = fabs(z.height);
    double s = _kind ? MIN(w / VOW, h / VOH) : MIN(w / VPW, h / VPH);
    return [NSString stringWithFormat:@"%.0f×%.0f px  %@  更新 %.0f fps", w, h, s == 1 ? @"等倍" : [NSString stringWithFormat:@"%.0f%%", s * 100], _session.outFPS];
}
- (void)refresh {
    VPState s = _session.state; BOOL on = s != VPStopped;
    _badge.stringValue = @[@"○ 停止中", @"◐ 準備中", @"● 仮想画面を表示中", @"● 見本を表示中"][s];
    _badge.textColor = @[NSColor.secondaryLabelColor, NSColor.systemOrangeColor, NSColor.systemGreenColor, NSColor.systemOrangeColor][s];
    _msg.stringValue = _quitting ? @"仮想画面が消えたことを確認してから終了します。" : _session.message ?: @"";
    _fIn.stringValue = @[@"なし", @"仮想画面（準備中）", @"仮想画面のデモ窓", @"見本（アプリ内で描画）"][s];
    _fVirtual.stringValue = _session.scaleText ?: s == VPStarting ? @"準備中" : _session.cleaning ? @"消えたか確認しています…" : _session.residue ?: @"使っていません";
    _fVirtual.textColor = _session.residue ? NSColor.systemRedColor : NSColor.labelColor;
    _fSrc.stringValue = _session.sourceSize.width && on ? [NSString stringWithFormat:@"%.0f×%.0f px  受信 %.0f fps", _session.sourceSize.width, _session.sourceSize.height, _session.inFPS] : @"なし";
    _fOut.stringValue = [self outputText];
    _fLeft.stringValue = on ? [NSString stringWithFormat:@"%.0f秒", ceil(_session.remaining)] : @"なし";
    _fPerm.stringValue = VPNeedsNoPermission() ? @"許可は不要（他の画面は取得しません）" : @"見本では不要";
    _bMock.enabled = !on; _bLive.enabled = !on && !_session.cleaning && !_session.residue; _bStop.enabled = on; _seg.enabled = on; _seg.selectedSegment = _kind;
    [_seg setEnabled:on && [self qualifies:self.selectedScreen] forSegment:2];
    _output.title = [NSString stringWithFormat:@"%@（%@）", _kind ? @"転送形式の確認" : @"縦プレビュー", s == VPMock ? @"見本" : @"仮想画面"];
    _rightLabel.stringValue = [NSString stringWithFormat:@"%@\n\n映像 %@\n\n出力 %@\n\n残り %@", _badge.stringValue, _fSrc.stringValue, _fOut.stringValue, _fLeft.stringValue];
    [self fitPanel];
}
#pragma mark ライフサイクル
- (BOOL)windowShouldClose:(NSWindow *)w { if (w != _panel) return YES; [self quit:nil]; return NO; }
- (void)windowWillClose:(NSNotification *)n { if (n.object == _output) [_session stop:@"プレビューを閉じたため停止しました。"]; }
- (void)observe {
    __weak typeof(self) w = self;
    _keys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) { VPController *s = w; return s ? [s handleKey:e] : e; }];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screensChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    for (NSString *x in @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceWillSleepNotification])
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(suspended:) name:x object:nil];
    // 非公開の通知名。届かない場合も、毎秒の gEnv 確認でロックを検出する。
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(suspended:) name:@"com.apple.screenIsLocked" object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [self observe];
    _signals = [NSMutableArray new];
    for (NSNumber *k in @[@SIGTERM, @SIGINT, @SIGHUP]) {
        signal(k.intValue, SIG_IGN);
        dispatch_source_t d = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, k.unsignedLongValue, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(d, ^{ [NSApp terminate:nil]; }); dispatch_resume(d); [_signals addObject:d];
    }
    [_session checkResidue]; // 以前の実験の残りがあれば知らせるだけ
    [_panel center]; NSRect vis = (_panel.screen ?: NSScreen.mainScreen).visibleFrame; // 右側にプレビューの場所を空ける
    [_panel setFrameOrigin:NSMakePoint(NSMinX(vis) + 40, NSMinY(_panel.frame))];
    [_panel makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
}
- (void)suspended:(NSNotification *)n { [_session stop:@"画面のロック、休止、またはユーザ切替のため停止しました。"]; }
- (void)applicationWillTerminate:(NSNotification *)n { [_session stop:@"終了します。"]; if (_keys) [NSEvent removeMonitor:_keys]; }
@end

#ifndef VP_TESTING
int main(void) {
    @autoreleasepool {
        NSApplication *a = NSApplication.sharedApplication; a.activationPolicy = NSApplicationActivationPolicyRegular;
        static VPController *c; c = [VPController new]; a.delegate = c;
        NSMenu *bar = [NSMenu new], *m = [NSMenu new]; NSMenuItem *i = [NSMenuItem new]; [bar addItem:i]; i.submenu = m;
        [m addItemWithTitle:@"MiniKVM Portrait Lab を終了" action:@selector(quit:) keyEquivalent:@"q"].target = c; a.mainMenu = bar;
        [a run];
    }
    return 0;
}
#endif
