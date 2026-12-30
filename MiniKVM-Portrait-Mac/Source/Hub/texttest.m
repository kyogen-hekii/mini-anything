// Offline text tests. Every AX, secure-input, modifier, input-source and event-posting call in Hub.m is
// replaced below before Hub.m is compiled in, so nothing real is read, focused or typed into.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <dlfcn.h>

static NSMutableDictionary<NSNumber *, NSMutableDictionary<NSString *, id> *> *gTree; // fake AX tree; NSNull = query fails
static BOOL gSecure, gASCII = YES;
static CGEventFlags gHID, gSession;
static int gPosts, gChanges;
static pid_t gPostPid;

static NSMutableDictionary *Node(AXUIElementRef e) {
    pid_t n = 0;
    AXUIElementGetPid(e, &n);
    return gTree[@(n)];
}
static AXError StubCopy(AXUIElementRef e, CFStringRef key, CFTypeRef *out) {
    id v = Node(e)[(__bridge NSString *)key];
    if (v == NSNull.null) return kAXErrorCannotComplete;
    if (!v) return kAXErrorAttributeUnsupported;
    *out = CFBridgingRetain(v);
    return kAXErrorSuccess;
}
static AXError StubWindow(AXUIElementRef e, CGWindowID *out) {
    *out = [Node(e)[@"wid"] unsignedIntValue];
    return *out ? kAXErrorSuccess : kAXErrorFailure;
}
static BOOL gHasPoint; // the window-point symbol exists. Hub.m keeps it once found, so this only ever goes from NO to YES
static void StubSetPoint(CGEventRef e, CGPoint p) {}
static void *StubSym(void *handle, const char *name) {
    if (!strcmp(name, "_AXUIElementGetWindow")) return (void *)StubWindow;
    if (!strcmp(name, "CGEventSetWindowLocation") && gHasPoint) return (void *)StubSetPoint;
    return NULL; // others missing
}
static AXError StubChange(void) { gChanges++; return kAXErrorFailure; }
static void StubPost(pid_t pid, CGEventRef e) { gPosts++; gPostPid = pid; }
static CGEventFlags StubFlags(CGEventSourceStateID s) { return s == kCGEventSourceStateHIDSystemState ? gHID : gSession; }
static CFTypeRef StubSource(void) { return CFRetain(kCFBooleanTrue); }

#define AXUIElementCopyAttributeValue StubCopy
#define AXUIElementSetMessagingTimeout(e, t) ((void)0)
#define AXUIElementSetAttributeValue(e, k, v) StubChange()
#define AXUIElementPerformAction(e, a) StubChange()
#define AXIsProcessTrusted() false
#define CGPreflightScreenCaptureAccess() false
#define IsSecureEventInputEnabled() gSecure
#define CGEventPostToPid StubPost
#define CGEventSourceFlagsState StubFlags
#define TISCopyCurrentKeyboardInputSource() StubSource()
#define TISGetInputSourceProperty(s, k) ((void *)(gASCII ? kCFBooleanTrue : kCFBooleanFalse))
#define dlsym StubSym
#import "Hub.m"

static int gFail, gCount;
#define CHECK(ok, name) do { gCount++; BOOL good = (ok); if (!good) gFail++; printf("%s %s\n", good ? "ok  " : "FAIL", name); } while (0)

static void Spin(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

static id Element(int n) { return CFBridgingRelease(AXUIElementCreateApplication(900000 + n)); }

// Real MKWorld checks over the fake tree.
@interface TreeWorld : MKWorld
@property int focusValue;
@end
@implementation TreeWorld
- (int)focus { return _focusValue; }
@end

// 0 app, 1 target window, 2 text field, 3 child of the window, 4 another window
static TreeWorld *Tree(void) {
    id app = Element(0), win = Element(1), field = Element(2), child = Element(3), other = Element(4);
    gTree = [NSMutableDictionary dictionary];
    gTree[@900000] = [@{ @"AXWindows": @[win, other], @"AXFocusedUIElement": field } mutableCopy];
    gTree[@900001] = [@{ @"wid": @77, @"AXSubrole": @"AXStandardWindow", @"AXModal": @NO, @"AXChildren": @[child, field] } mutableCopy];
    gTree[@900002] = [@{ @"wid": @77, @"AXRole": @"AXTextArea", @"AXWindow": win } mutableCopy];
    gTree[@900003] = [@{ @"wid": @77, @"AXRole": @"AXGroup" } mutableCopy];
    gTree[@900004] = [@{ @"wid": @78, @"AXSubrole": @"AXStandardWindow", @"AXModal": @NO } mutableCopy];
    TreeWorld *w = [TreeWorld new];
    w.focusValue = 1;
    [w setValue:@900000 forKey:@"_pid"];
    [w setValue:@77 forKey:@"_wid"];
    [w setValue:app forKey:@"_app"];
    [w setValue:win forKey:@"_win"];
    [w setValue:NSRunningApplication.currentApplication forKey:@"_running"];
    gSecure = NO;
    return w;
}
static BOOL Refused(int node, NSString *key, id value) { // one change to a good tree must refuse
    TreeWorld *w = Tree();
    BOOL before = [w editor] != nil;
    gTree[@(900000 + node)][key] = value;
    return before && ![w editor];
}

@interface FakeWorld : MKWorld
@property CGRect now;
@property int focusValue, raises, looks;
@property BOOL gone, held, kana;
@property NSString *block;
@property id field;
@property NSMutableArray *events;
@property (copy) void (^onPost)(NSUInteger count);
@end
@implementation FakeWorld
- (instancetype)init {
    if ((self = [super init])) { _now = CGRectMake(50, 60, 900, 700); _focusValue = 1; _field = @"field"; _events = [NSMutableArray array]; }
    return self;
}
- (CGWindowID)wid { return 77; }
- (NSString *)blocked { return _block; }
- (NSArray<NSDictionary *> *)choices { return @[]; }
- (NSString *)attach:(NSDictionary *)choice { return nil; }
- (BOOL)axFrame:(CGRect *)out { *out = _now; return !_gone; }
- (BOOL)cgFrame:(CGRect *)out { *out = _now; return !_gone; }
- (void)setFrame:(CGRect)r { _now = r; }
- (void)raise { _raises++; }
- (BOOL)frontmost { return _focusValue == 1; }
- (int)focus { return _focusValue; }
- (BOOL)clearAt:(CGPoint)p { return YES; }
- (id)editor { _looks++; return _field; }
- (BOOL)modifiers { return _held; }
- (BOOL)converts { return _kana; }
- (void)post:(CGEventRef)e {
    [_events addObject:CFBridgingRelease(CGEventCreateCopy(e))];
    if (_onPost) _onPost(_events.count);
}
- (void)capture:(void (^)(CGImageRef))image fail:(void (^)(NSString *))fail {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, (size_t)_now.size.width * 2, (size_t)_now.size.height * 2, 8, 0, cs,
                                           (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGImageRef i = CGBitmapContextCreateImage(c);
    image(i);
    CGImageRelease(i);
    CGContextRelease(c);
    CGColorSpaceRelease(cs);
}
- (void)endCapture {}
@end

static MKHub *Begin(FakeWorld *w) {
    MKHub *h = [[MKHub alloc] initWithWorld:w];
    CGRect screen = CGRectMake(0, 0, 1000, 1000);
    [h begin:@{@"role": @2, @"pid": @123, @"wid": @77} area:screen full:screen scale:2
       frame:^(CGImageRef p, NSString *q) {} error:^(NSString *m) {}];
    return h;
}
static MKHub *Live(FakeWorld *w) { MKHub *h = Begin(w); Spin(0.7); return h; }
static BOOL Text(MKHub *h, NSString *s) { return [h input:[@"text:" stringByAppendingString:s] x:0 y:0]; }

// The typed text, or nil unless events are exactly plain down/up pairs carrying the same string.
static NSString *Typed(FakeWorld *w) {
    NSMutableString *all = [NSMutableString string];
    for (NSUInteger i = 0; i < w.events.count; i++) {
        CGEventRef e = (__bridge CGEventRef)w.events[i];
        unichar u[64];
        UniCharCount n = 0;
        CGEventKeyboardGetUnicodeString(e, 64, &n, u);
        NSString *s = [NSString stringWithCharacters:u length:n];
        CGEventFlags chord = kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift | kCGEventFlagMaskCommand;
        if (CGEventGetType(e) != (i % 2 ? kCGEventKeyUp : kCGEventKeyDown) || (CGEventGetFlags(e) & chord) || n > 20 ||
            CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode) != 0) return nil;
        if (i % 2 == 0) [all appendString:s];
        else if (![all hasSuffix:s]) return nil;
    }
    return w.events.count % 2 ? nil : all;
}
static NSString *Repeat(NSString *s, int n) { return [@"" stringByPaddingToLength:s.length * n withString:s startingAtIndex:0]; }
static NSString *Scalar(UTF32Char c) { return [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding]; }

int main(void) {
    @autoreleasepool {
        // ---- validation and splitting
        NSString *family = @"👨‍👩‍👧‍👦", *england = @"🏴󠁧󠁢󠁥󠁮󠁧󠁿", *kiss = @"👩🏽‍❤️‍💋‍👨🏽";
        NSArray *good = @[@"a", @" ", @"日本語の文章、「テスト」です。", @"がぱ", @"é", family, england, kiss, @"🇯🇵🇫🇷", @"1️⃣",
                          @"𠮷野家", [Repeat(@"あ", 19) stringByAppendingString:family], Repeat(family, 13), Repeat(@"😀", 96), Repeat(@"字", 96)];
        BOOL ok = YES;
        for (NSString *s in good) {
            NSArray<NSString *> *p = MKPieces(s);
            ok = ok && p && [[p componentsJoinedByString:@""] isEqualToString:s];
            NSUInteger at = 0;
            for (NSString *piece in p) {
                ok = ok && piece.length >= 1 && piece.length <= 20 && [s rangeOfComposedCharacterSequenceAtIndex:at].location == at;
                at += piece.length;
            }
        }
        CHECK(ok, "pieces: lossless, 1..20 units, never inside a character");
        CHECK(!MKPieces(@"") && !MKPieces(Repeat(@"字", 97)) && !MKPieces(Repeat(@"😀", 97)), "pieces: 1..96 code points");
        CHECK(!MKPieces([@"e" stringByAppendingString:Repeat(@"́", 25)]), "pieces: oversized character refused");
        ok = YES;
        for (UTF32Char c = 0; c < 0xA0; c++) if (c < 0x20 || c > 0x7E) ok = ok && !MKPieces([NSString stringWithFormat:@"a%@b", Scalar(c)]);
        CHECK(ok, "refused: C0 (return, tab, escape), delete, C1");
        ok = YES;
        for (NSNumber *n in @[@0x2028, @0x2029, @0xF700, @0xF728, @0xE000, @0xFFFE, @0xFFFF, @0x1FFFF, @0xFDD0, @0x202E, @0x2066, @0xFEFF, @0x200B, @0xF0000, @0x10FFFD])
            ok = ok && !MKPrintable(n.unsignedIntValue);
        CHECK(ok, "refused: line breaks, AppKit function keys, private use, noncharacters, invisible controls");
        unichar lone[] = { 'a', 0xD83D, 'b' }, low[] = { 0xDE00 }, tail[] = { 'a', 0xD83D };
        CHECK(!MKPieces([NSString stringWithCharacters:lone length:3]) && !MKPieces([NSString stringWithCharacters:low length:1]) &&
              !MKPieces([NSString stringWithCharacters:tail length:2]), "refused: lone surrogates");

        // ---- window-point symbol missing. Must stay before anything that finds it: Hub.m never looks again after that.
        {
            FakeWorld *w = [FakeWorld new];
            MKHub *h = Live(w);
            [h input:@"up" x:720 y:988]; Spin(0.4);
            int total = 0;
            for (id e in w.events) total += (int)CGEventGetIntegerValueField((__bridge CGEventRef)e, kCGScrollWheelEventPointDeltaAxis1);
            CHECK(total == 160 && [h.scrollStatus hasPrefix:@"送信済み"], "scroll works without the optional window-point symbol");
            [w.events removeAllObjects];
            CHECK(![h input:@"tap" x:720 y:988] && ![h input:@"right" x:720 y:988], "click refused without the window-point symbol");
            Spin(0.1);
            CHECK(w.events.count == 0, "refused click sends nothing, not even a release");
        }
        gHasPoint = YES; // everything below runs with the stub setter

        // ---- delivery
        FakeWorld *w = [FakeWorld new];
        MKHub *h = Begin(w);
        CHECK(!Text(h, @"早い"), "before live: refused");
        Spin(0.7);
        NSString *mixed = [NSString stringWithFormat:@"会議は3時から。%@が ok %@", family, england];
        int raises = w.raises;
        w.held = YES;
        CHECK(Text(h, mixed) && w.events.count == 0, "accepted, nothing sent while accepting");
        Spin(0.15);
        CHECK(w.events.count == 0, "modifiers held: waits");
        w.held = NO;
        Spin(0.1);
        CHECK([Typed(w) isEqualToString:mixed], "modifiers up: exact text, down/up pairs, no flags");
        NSUInteger sent = w.events.count;
        Spin(0.7);
        CHECK(w.events.count == sent && sent == MKPieces(mixed).count * 2, "sent once");
        CHECK(w.raises == raises, "text never raises the target");
        ok = YES;
        for (NSString *s in good) { [w.events removeAllObjects]; ok = ok && Text(h, s); Spin(0.08); ok = ok && [Typed(w) isEqualToString:s]; }
        CHECK(ok, "every valid sample arrives unchanged, one after another");
        [w.events removeAllObjects];
        CHECK(!Text(h, @"") && !Text(h, @"改行\n") && !Text(h, @"\r") && !Text(h, @"\t") && ![h input:@"text" x:0 y:0], "invalid text refused");
        __block BOOL other = YES;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ other = Text(h, @"別"); dispatch_semaphore_signal(done); });
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        CHECK(!other, "other thread refused");
        Spin(0.1);
        CHECK(w.events.count == 0, "refused text sends nothing");

        // ---- cancelling while waiting
        w.held = YES;
        CHECK(Text(h, @"時間切れ"), "timeout: accepted");
        Spin(0.65); w.held = NO; Spin(0.2);
        CHECK(w.events.count == 0, "timeout: dropped, no late send");

        w.held = YES; Text(h, @"前");
        CHECK([h input:@"tap" x:720 y:988], "new action accepted");
        w.held = NO; Spin(0.2);
        CHECK(w.events.count == 2 && CGEventGetType((__bridge CGEventRef)w.events[0]) == kCGEventLeftMouseDown, "new action drops text");
        [w.events removeAllObjects];
        w.held = YES; Text(h, @"前"); [h input:@"unknown" x:0 y:0]; w.held = NO; Spin(0.1);
        CHECK(w.events.count == 0, "unknown action drops text");
        w.held = YES; Text(h, @"前"); [h input:@"flow0" x:720 y:988]; w.held = NO; Spin(0.35);
        BOOL scrolled = w.events.count > 1;
        for (id e in w.events) scrolled = scrolled && CGEventGetType((__bridge CGEventRef)e) == kCGEventScrollWheel;
        CHECK(scrolled, "flow drops text");
        [w.events removeAllObjects];
        w.held = YES; Text(h, @"一");
        CHECK(!Text(h, @"二"), "second text refused while one waits");
        w.held = NO; Spin(0.1);
        CHECK(w.events.count == 0, "ambiguous pair: neither is sent");
        CHECK(Text(h, @"三"), "next text accepted"); Spin(0.1);
        CHECK([Typed(w) isEqualToString:@"三"], "next text sent");
        [w.events removeAllObjects];

        w.held = YES; Text(h, @"焦点"); w.focusValue = 0; Spin(0.06); w.focusValue = 1; w.held = NO; Spin(0.1);
        CHECK(w.events.count == 0, "focus loss drops text even if focus returns");
        w.held = YES; Text(h, @"欄"); w.field = @"other field"; w.held = NO; Spin(0.1);
        CHECK(w.events.count == 0, "another field: dropped");
        w.held = YES; Text(h, @"欄"); w.field = nil; w.held = NO; Spin(0.1);
        CHECK(w.events.count == 0, "field turns secure or unclear: dropped");

        // ---- refusing at once
        CHECK(!Text(h, @"欄"), "no safe field: refused");
        w.field = @"field";
        w.focusValue = 0; ok = !Text(h, @"外"); w.focusValue = -1; ok = ok && !Text(h, @"外"); w.focusValue = 1;
        CHECK(ok && w.raises == raises, "not focused: refused, not raised");
        w.kana = YES;
        CHECK(!Text(h, @"3時") && !Text(h, @"abc"), "kana mode: text with ASCII refused");
        CHECK(Text(h, @"三時です。"), "kana mode: text without ASCII accepted"); Spin(0.1);
        w.kana = NO; [w.events removeAllObjects];
        [h input:@"tap" x:720 y:988];
        CHECK(!Text(h, @"押下中"), "button held: refused"); Spin(0.1);
        [w.events removeAllObjects];
        [h input:@"fastUp" x:720 y:988];
        CHECK(Text(h, @"停止"), "text during scroll accepted"); Spin(0.4);
        CHECK([Typed(w) isEqualToString:@"停止"], "text ends the scroll");
        [w.events removeAllObjects];
        [h input:@"up" x:720 y:988]; Spin(0.4);
        int total = 0;
        for (id e in w.events) total += (int)CGEventGetIntegerValueField((__bridge CGEventRef)e, kCGScrollWheelEventPointDeltaAxis1);
        CHECK(total == 160 && [h.scrollStatus hasPrefix:@"送信済み"], "scroll after text: full distance");
        [w.events removeAllObjects];

        // ---- between pieces
        NSString *lengthy = Repeat(@"字", 90);
        __weak FakeWorld *ww = w;
        w.onPost = ^(NSUInteger n) { if (n == 2) ww.field = @"password"; };
        Text(h, lengthy); Spin(0.1);
        CHECK([Typed(w) isEqualToString:Repeat(@"字", 20)], "field changes after piece 1: rest dropped");
        [w.events removeAllObjects]; w.field = @"field";
        w.onPost = ^(NSUInteger n) { if (n == 2) ww.held = YES; };
        Text(h, lengthy); Spin(0.1); w.held = NO; Spin(0.2);
        CHECK(w.events.count == 2, "modifiers return after piece 1: rest dropped, no resume");
        [w.events removeAllObjects];
        __weak MKHub *wh = h;
        w.onPost = ^(NSUInteger n) { if (n == 2) [wh stop]; };
        Text(h, lengthy); Spin(0.1);
        CHECK(w.events.count == 2 && !Text(h, @"後"), "stop inside a send: rest dropped, stopped hub refuses");

        // ---- stop, lock, move, dealloc
        w = [FakeWorld new]; h = Live(w);
        w.held = YES; Text(h, @"停止"); [h stop]; w.held = NO; Spin(0.2);
        CHECK(w.events.count == 0, "stop drops text");
        w = [FakeWorld new]; h = Live(w);
        w.block = @"lock"; ok = !Text(h, @"鍵"); w.block = nil;
        w.held = YES; ok = ok && Text(h, @"鍵"); w.block = @"lock"; Spin(0.05); w.block = nil; w.held = NO; Spin(0.1);
        CHECK(ok && w.events.count == 0, "locked: refused and dropped");
        w.held = YES; ok = Text(h, @"移動"); CGRect was = w.now; w.now = CGRectOffset(was, 30, 0); Spin(0.05); w.now = was; w.held = NO; Spin(0.1);
        CHECK(ok && w.events.count == 0, "moved window: dropped");
        w = [FakeWorld new];
        __weak MKHub *gone = nil;
        @autoreleasepool { MKHub *temp = Live(w); gone = temp; w.held = YES; Text(temp, @"解放"); temp = nil; }
        w.held = NO; Spin(0.2);
        CHECK(!gone && w.events.count == 0, "released hub: nothing kept, nothing sent");

        // ---- real MKWorld over the fake AX tree
        TreeWorld *t = Tree();
        CHECK([[t editor] isEqual:Element(2)], "editor: ordinary field found, comparable");
        gSecure = YES; CHECK(![t editor], "editor: secure event input"); gSecure = NO;
        t.focusValue = 0; CHECK(![t editor], "editor: other window focused");
        CHECK(Refused(2, @"AXSubrole", @"AXSecureTextField"), "editor: secure field");
        CHECK(Refused(2, @"AXContainsProtectedContent", @YES), "editor: protected content");
        CHECK(Refused(3, @"AXRole", @"AXSheet"), "editor: sheet");
        CHECK(Refused(1, @"AXModal", @YES) && Refused(4, @"AXModal", @YES), "editor: modal window");
        CHECK(Refused(4, @"AXSubrole", @"AXDialog") && Refused(4, @"AXSubrole", @"AXSystemDialog"), "editor: dialog");
        CHECK(Refused(1, @"AXSubrole", @"AXDialog") && Refused(1, @"AXMinimized", @YES), "editor: target not standard");
        CHECK(Refused(2, @"AXWindow", Element(4)), "editor: field in another window");
        CHECK(Refused(2, @"AXRole", @"AXButton") && Refused(2, @"AXRole", @"AXWebArea"), "editor: not a text field");
        CHECK(Refused(0, @"AXFocusedUIElement", @"x") && Refused(0, @"AXWindows", @[]), "editor: malformed answers");
        ok = YES;
        for (NSArray *q in @[@[@0, @"AXFocusedUIElement"], @[@0, @"AXWindows"], @[@1, @"AXChildren"], @[@1, @"AXModal"], @[@4, @"AXSubrole"], @[@3, @"AXRole"],
                             @[@2, @"AXRole"], @[@2, @"AXSubrole"], @[@2, @"AXWindow"], @[@2, @"AXContainsProtectedContent"]])
            ok = ok && Refused([q[0] intValue], q[1], NSNull.null);
        CHECK(ok, "editor: any failed query refuses");
        ok = ![t modifiers];
        for (NSNumber *f in @[@(kCGEventFlagMaskControl), @(kCGEventFlagMaskAlternate), @(kCGEventFlagMaskShift), @(kCGEventFlagMaskCommand)]) {
            gHID = f.unsignedLongLongValue; ok = ok && [t modifiers]; gHID = 0;
            gSession = f.unsignedLongLongValue; ok = ok && [t modifiers]; gSession = 0;
        }
        gHID = kCGEventFlagMaskAlphaShift; ok = ok && ![t modifiers]; gHID = 0;
        CHECK(ok, "modifiers: hardware or session, caps lock ignored");
        ok = ![t converts]; gASCII = NO; ok = ok && [t converts]; gASCII = YES;
        CHECK(ok, "converts: follows the input source");
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, true);
        [t post:e];
        CFRelease(e);
        CHECK(gPosts == 1 && gPostPid == 900000, "post: only to the target process (stub)");
        CHECK(gChanges == 0, "no AX change was attempted");
        printf("%d checks, %d failed\n", gCount, gFail);
    }
    return gFail ? 1 : 0;
}
