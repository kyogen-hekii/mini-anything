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
static double gSlow; // seconds each query takes
static void (^gOnCopy)(NSString *key); // something changes while the app is being asked
static AXError StubCopy(AXUIElementRef e, CFStringRef key, CFTypeRef *out) {
    if (gSlow > 0) [NSThread sleepForTimeInterval:gSlow];
    if (gOnCopy) gOnCopy((__bridge NSString *)key);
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

static NSArray<NSDictionary *> *gAbove; // windows above the target, nil = the query fails
static CFArrayRef StubList(CGWindowListOption option, CGWindowID wid) {
    BOOL right = option == (kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements) && wid == 77;
    return right && gAbove ? CFBridgingRetain(gAbove) : NULL;
}

// Stands in for NSTask in all of Hub.m, so no process is ever started.
@interface StubTask : NSObject
@property (copy) NSURL *executableURL;
@property (copy) NSArray<NSString *> *arguments;
@property (strong) id standardInput, standardOutput, standardError;
@property (getter=isRunning) BOOL running;
- (BOOL)launchAndReturnError:(NSError **)error;
@end
static NSMutableArray<StubTask *> *gTasks; // launched ones
static BOOL gLaunchFails;
@implementation StubTask
- (BOOL)launchAndReturnError:(NSError **)error {
    if (gLaunchFails) return NO;
    [gTasks addObject:self];
    return _running = YES;
}
@end

#define NSTask StubTask
#define AXUIElementCopyAttributeValue StubCopy
#define AXUIElementSetMessagingTimeout(e, t) ((void)0)
#define AXUIElementSetAttributeValue(e, k, v) StubChange()
#define AXUIElementPerformAction(e, a) StubChange()
#define AXIsProcessTrusted() false
#define CGPreflightScreenCaptureAccess() false
#define IsSecureEventInputEnabled() gSecure
#define CGEventPostToPid StubPost
#define CGWindowListCopyWindowInfo StubList
#define CGEventSourceFlagsState StubFlags
#define TISCopyCurrentKeyboardInputSource() StubSource()
#define TISGetInputSourceProperty(s, k) ((void *)(gASCII ? kCFBooleanTrue : kCFBooleanFalse))
#define dlsym StubSym
#import "Hub.m"

static int gFail, gCount;
#define CHECK(ok, name) do { gCount++; BOOL good = (ok); if (!good) gFail++; printf("%s %s\n", good ? "ok  " : "FAIL", name); } while (0)

static void Spin(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

static id Element(int n) { return CFBridgingRelease(AXUIElementCreateApplication(900000 + n)); }

// Stands in for NSRunningApplication.
@interface FakeRun : NSObject
@property NSString *bundleIdentifier;
@property pid_t processIdentifier;
@property (getter=isTerminated) BOOL terminated;
@property NSURL *bundleURL, *executableURL;
@property NSApplicationActivationPolicy activationPolicy; // 0 is an ordinary app
@end
@implementation FakeRun
@end

// Real MKWorld checks over the fake tree.
@interface TreeWorld : MKWorld
@property int focusValue;
@property BOOL asksFocus; // the real focus check instead of focusValue
@property FakeRun *fronted; // the app in front
@property NSArray *haasList;
@end
@implementation TreeWorld
- (int)focus { return _asksFocus ? [super focus] : _focusValue; }
- (NSRunningApplication *)front { return (id)_fronted; }
- (NSArray<NSRunningApplication *> *)haasApps { return _haasList; }
@end

// 0 app, 1 target window, 2 text field, 3 child of the window, 4 another window
static TreeWorld *Tree(void) {
    id app = Element(0), win = Element(1), field = Element(2), child = Element(3), other = Element(4);
    gTree = [NSMutableDictionary dictionary];
    gTree[@900000] = [@{ @"AXWindows": @[win, other], @"AXFocusedUIElement": field, @"AXFocusedWindow": win } mutableCopy];
    gTree[@900001] = [@{ @"wid": @77, @"AXSubrole": @"AXStandardWindow", @"AXModal": @NO, @"AXChildren": @[child, field] } mutableCopy];
    gTree[@900002] = [@{ @"wid": @77, @"AXRole": @"AXTextArea", @"AXWindow": win } mutableCopy];
    gTree[@900003] = [@{ @"wid": @77, @"AXRole": @"AXGroup" } mutableCopy];
    gTree[@900004] = [@{ @"wid": @78, @"AXSubrole": @"AXStandardWindow", @"AXModal": @NO } mutableCopy];
    TreeWorld *w = [TreeWorld new];
    w.focusValue = 1;
    w.fronted = [FakeRun new];
    w.fronted.processIdentifier = 900000;
    [w setValue:@900000 forKey:@"_pid"];
    [w setValue:@77 forKey:@"_wid"];
    [w setValue:app forKey:@"_app"];
    [w setValue:win forKey:@"_win"];
    [w setValue:NSRunningApplication.currentApplication forKey:@"_running"];
    gAbove = @[@{ @"kCGWindowNumber": @5, @"kCGWindowOwnerPID": @1 }];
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
@property BOOL secret, busy; // a key would reach something protected; the last Haas request is still running
@property int haasCode;
@property NSMutableArray<NSNumber *> *asked; // Haas requests that got through, YES for cancel
@property TreeWorld *tree; // when set, the real checks over the fake tree decide what is safe
@property (copy) void (^onTrouble)(void); // runs while the target is being asked whether a toggle may go out
@property int full, windows; // full looks so far; windows of the app above the target
@property BOOL dialog, vague; // one of them is a dialog; the mark cannot be read
@property (copy) void (^onKeyable)(void); // runs during a full look
@end
@implementation FakeWorld
- (BOOL)keyable { _full++; if (_onKeyable) _onKeyable(); return _tree ? [_tree keyable] : !_secret && !_dialog; }
- (NSArray *)keyMark { return _tree ? [_tree keyMark] : _secret || _vague ? nil : @[@"spot", @(_windows)]; }
- (int)haasTrouble {
    if (_onTrouble) _onTrouble();
    return _tree ? [_tree haasTrouble] : _secret || _focusValue < 0 ? 6 : _focusValue ? 0 : 5;
}
- (NSArray<NSRunningApplication *> *)haasApps { return @[]; }
- (BOOL)haasBusy { return _busy; }
- (int)haas:(BOOL)cancel { if (!_asked) _asked = [NSMutableArray array]; [_asked addObject:@(cancel)]; return _haasCode; }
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
- (BOOL)frontmost { return _tree.asksFocus ? [_tree frontmost] : _focusValue == 1; }
- (int)focus { return _tree.asksFocus ? [_tree focus] : _focusValue; }
- (BOOL)clearAt:(CGPoint)p { return YES; }
- (id)editor { _looks++; return _tree ? [_tree editor] : _field; }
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

// ---- pad keys
static BOOL Pad(MKHub *h, int x) { return [h input:@"padKey" x:x y:1446]; }

// "123 125" for exactly one plain down and up of each key with the flags a keyboard gives it, nil for anything else.
static NSString *Struck(FakeWorld *w) {
    NSMutableArray *all = [NSMutableArray array];
    if (w.events.count % 2) return nil;
    for (NSUInteger i = 0; i < w.events.count; i++) {
        CGEventRef e = (__bridge CGEventRef)w.events[i];
        int64_t code = CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode);
        BOOL chord = code == 8 || code == 9 || code == 7 || code == 0 || code == 6 || code == 27; // C V X A Z minus
        uint64_t want = code >= 123 && code <= 126 ? 0xA00000 : code == 117 ? 0x800000 : chord ? 0x100000 : 0; // keypad + fn, fn, command, none
        uint64_t flags = CGEventGetFlags(e) & 0xFFFF0000;
        BOOL shift = code == 27 && flags == 0x120000; // command + shift, only for zoom in
        if (CGEventGetType(e) != (i % 2 ? kCGEventKeyUp : kCGEventKeyDown) || (flags != want && !shift) ||
            CGEventGetIntegerValueField(e, kCGKeyboardEventAutorepeat)) return nil;
        NSString *name = [NSString stringWithFormat:shift ? @"S%lld" : @"%lld", code];
        if (i % 2 == 0) [all addObject:name];
        else if (![all.lastObject isEqual:name]) return nil;
    }
    return [all componentsJoinedByString:@" "];
}

// A live hub whose slow health timer is off, so the pad's own check alone must notice trouble.
static MKHub *Quiet(FakeWorld *w) { MKHub *h = Live(w); [[h valueForKey:@"_health"] invalidate]; return h; }

static NSArray<NSString *> *Troubles(void) { return @[@"focus elsewhere", @"system dialog", @"protected", @"locked", @"moved", @"closed"]; }
static void Trouble(FakeWorld *w, NSUInteger i, BOOL on) {
    static CGRect was;
    if (i == 0) w.focusValue = on ? 0 : 1;
    if (i == 1) w.focusValue = on ? -1 : 1;
    if (i == 2) w.secret = on;
    if (i == 3) w.block = on ? @"lock" : nil;
    if (i == 4) { if (on) was = w.now; w.now = on ? CGRectOffset(was, 30, 0) : was; }
    if (i == 5) w.gone = on;
}

static void TestPad(void) {
    FakeWorld *w = [FakeWorld new];
    w.field = nil; // as in Rex: no ordinary text field anywhere in this test
    MKHub *h = Begin(w);
    CHECK(!Pad(h, 1), "pad: refused before live");
    Spin(0.7);
    [[h valueForKey:@"_health"] invalidate];
    __block int replies = 0;
    h.haasReply = ^(int code) { replies++; };
    int raises = w.raises, looks = w.looks;
    static const int codes[9] = { 123, 125, 126, 124, 51, 117, 36, 53, 48 };
    BOOL ok = YES;
    for (int x = 1; x <= 9; x++) {
        [w.events removeAllObjects];
        ok = ok && Pad(h, x) && !w.events.count;
        Spin(0.08);
        ok = ok && [Struck(w) isEqual:@(codes[x - 1]).stringValue];
    }
    CHECK(ok, "pad: nine keys, right codes and flags, one down and up each, no text field needed");
    static const int chords[5] = { 8, 9, 7, 0, 6 };
    ok = YES;
    for (int x = 12; x <= 16; x++) {
        [w.events removeAllObjects];
        ok = ok && Pad(h, x) && !w.events.count;
        Spin(0.08);
        ok = ok && [Struck(w) isEqual:@(chords[x - 12]).stringValue];
    }
    CHECK(ok, "pad: Cmd+C, V, X, A, Z, command only, one down and up each, no text field needed");
    ok = YES;
    for (int x = 17; x <= 18; x++) {
        [w.events removeAllObjects];
        ok = ok && Pad(h, x) && !w.events.count;
        Spin(0.08);
        ok = ok && [Struck(w) isEqual:x == 17 ? @"S27" : @"27"];
    }
    CHECK(ok, "pad: zoom in Cmd+Shift+minus, zoom out Cmd+minus, one down and up each, no text field needed");
    CHECK(w.looks == looks, "pad: the text field is not even asked for");
    [w.events removeAllObjects];
    ok = YES;
    for (NSNumber *x in @[@0, @-1, @19, @20, @256, @257, @1446, @INT_MAX, @INT_MIN]) ok = ok && !Pad(h, x.intValue);
    for (NSNumber *y in @[@0, @1445, @1447, @-1446, @(1446 + 65536), @INT_MAX]) for (int x = 1; x <= 18; x++) ok = ok && ![h input:@"padKey" x:x y:y.intValue];
    for (NSString *bad in @[@"padkey", @"PadKey", @"padKey ", @" padKey", @"padKey1", @"padKey\n", @"pad", @""]) ok = ok && ![h input:bad x:1 y:1446];
    __block BOOL other = YES;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ other = Pad(h, 1) || Pad(h, 10); dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Spin(0.1);
    CHECK(ok && !other && !w.events.count && !w.asked.count, "pad: other x, y, names and threads refused");

    // Waiting for the modifiers.
    w.held = YES;
    ok = Pad(h, 7); Spin(0.2);
    ok = ok && !w.events.count;
    w.held = NO; Spin(0.08);
    ok = ok && [Struck(w) isEqual:@"36"];
    Spin(0.6);
    CHECK(ok && w.events.count == 2, "pad: waits for the modifiers, then sent once");
    [w.events removeAllObjects];
    w.held = YES; ok = Pad(h, 7); Spin(0.6); w.held = NO; Spin(0.2);
    CHECK(ok && !w.events.count, "pad: modifiers held too long: dropped, no late send");
    for (NSUInteger i = 0; i < Troubles().count; i++) {
        Trouble(w, i, YES); ok = !Pad(h, 5); Trouble(w, i, NO); Spin(0.08);
        w.held = YES; ok = ok && Pad(h, 5); Trouble(w, i, YES); Spin(0.06); Trouble(w, i, NO); w.held = NO; Spin(0.1);
        CHECK(ok && !w.events.count, ([NSString stringWithFormat:@"pad, %@: refused at once, dropped while waiting, no resume", Troubles()[i]].UTF8String));
    }

    // Quick taps.
    w.held = YES; ok = Pad(h, 1) && Pad(h, 1) && Pad(h, 5); w.held = NO; Spin(0.1);
    CHECK(ok && [Struck(w) isEqual:@"123 123 51"], "pad: quick taps all go out, in order, once each");
    [w.events removeAllObjects];
    w.held = YES; ok = Pad(h, 1); Spin(0.3); ok = ok && Pad(h, 5); Spin(0.25); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "pad: first tap ran out of time: a later one does not go alone");
    __weak FakeWorld *ww = w;
    w.onPost = ^(NSUInteger n) { if (n == 2) ww.held = YES; };
    w.held = YES; ok = Pad(h, 1); Spin(0.3); ok = ok && Pad(h, 5); w.held = NO; Spin(0.35);
    ok = ok && [Struck(w) isEqual:@"123"];
    w.held = NO; Spin(0.06);
    CHECK(ok && [Struck(w) isEqual:@"123 51"], "pad: modifiers return between taps: the next one waits its own time");
    [w.events removeAllObjects];
    w.onPost = ^(NSUInteger n) { if (n == 2) ww.focusValue = 0; };
    w.held = YES; ok = Pad(h, 7) && Pad(h, 7); w.held = NO; Spin(0.1); w.focusValue = 1; Spin(0.1);
    CHECK(ok && [Struck(w) isEqual:@"36"], "pad: focus lost after the first of two: second dropped");
    w.onPost = nil; [w.events removeAllObjects];
    w.held = YES; ok = YES;
    for (int i = 0; i < 8; i++) ok = ok && Pad(h, 3);
    ok = ok && !Pad(h, 3); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "pad: a jam of more than eight is dropped");
    w.held = YES; ok = Pad(h, 5) && ![h input:@"padKey" x:5 y:0]; w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "pad: a bad request drops what waits");

    // Together with other actions.
    w.field = @"field";
    w.held = YES; ok = Text(h, @"文") && !Pad(h, 7); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "return while text waits: neither is sent");
    w.held = YES; ok = Pad(h, 7) && !Text(h, @"文"); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "text while a key waits: neither is sent");
    w.held = YES; ok = Pad(h, 7) && [h input:@"tap" x:720 y:988] && !Pad(h, 7); w.held = NO; Spin(0.1);
    CHECK(ok && w.events.count == 2 && CGEventGetType((__bridge CGEventRef)w.events[0]) == kCGEventLeftMouseDown, "tap drops a waiting key, key refused while the button is held");
    [w.events removeAllObjects];
    ok = [h input:@"fastUp" x:720 y:988]; Spin(0.06);
    ok = ok && Pad(h, 2);
    NSUInteger n = w.events.count;
    int64_t phase = CGEventGetIntegerValueField((__bridge CGEventRef)w.events.lastObject, kCGScrollWheelEventScrollPhase);
    Spin(0.4);
    [w.events removeObjectsInRange:NSMakeRange(0, n)];
    CHECK(ok && n > 1 && phase == kCGScrollPhaseEnded && [Struck(w) isEqual:@"125"], "key during a scroll: scroll ended first, then the key");
    [w.events removeAllObjects];
    CHECK(!replies && !w.asked.count && w.raises == raises, "pad: keys give no Haas answer and never raise the target");

    // Stopping.
    __weak MKHub *wh = h;
    w.onPost = ^(NSUInteger k) { if (k == 2) [wh stop]; };
    w.held = YES; ok = Pad(h, 1) && Pad(h, 1); w.held = NO; Spin(0.1);
    CHECK(ok && [Struck(w) isEqual:@"123"] && !Pad(h, 1) && !Pad(h, 10), "pad: stop inside a key: rest dropped, then refused");
    w = [FakeWorld new]; h = Live(w);
    w.held = YES; ok = Pad(h, 1); [h stop]; w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "pad: stop drops a waiting key");
}

// ---- bursts of pad keys
static int X(int a, int b, int c) { return (a << 8) | (b << 4) | c; }
static BOOL Burst(MKHub *h, int a, int b, int c) { return [h input:@"padBurst" x:X(a, b, c) y:1446]; }
static NSString *Codes(NSArray<NSNumber *> *keys) { // what Struck gives for these pad keys
    static const int codes[9] = { 123, 125, 126, 124, 51, 117, 36, 53, 48 };
    NSMutableArray *out = [NSMutableArray array];
    for (NSNumber *k in keys) [out addObject:@(codes[k.intValue - 1]).stringValue];
    return [out componentsJoinedByString:@" "];
}

static void TestBurst(void) {
    FakeWorld *w = [FakeWorld new];
    w.field = nil; // no text field needed, as for single keys
    MKHub *h = Begin(w);
    CHECK(!Burst(h, 5, 5, 5), "burst: refused before live");
    Spin(0.7);
    [[h valueForKey:@"_health"] invalidate];
    __weak FakeWorld *ww = w;
    int raises = w.raises, looks = w.looks;

    // Every x there is a use for, and none other.
    int right = 0;
    BOOL ok = YES;
    for (int x = -0x1000; x <= 0x12000; x++) if (MKBurst(x)) right++;
    for (int a = 1; a <= 6; a++) for (int b = 0; b <= 6; b++) for (int c = 0; c <= (b ? 6 : 0); c++) {
        NSArray *want = c ? @[@(a), @(b), @(c)] : b ? @[@(a), @(b)] : @[@(a)];
        ok = ok && [MKBurst(X(a, b, c)) isEqual:want];
        right--;
        [w.events removeAllObjects];
        w.held = YES; ok = ok && Burst(h, a, b, c) && !w.events.count; w.held = NO; [h padTick];
        ok = ok && [Struck(w) isEqual:Codes(want)];
    }
    CHECK(ok && !right, "burst: all 258 valid ones, right keys in order, one down and up each, nothing else is valid");
    CHECK(w.looks == looks && w.raises == raises, "burst: no text field asked for, target never raised");
    [w.events removeAllObjects];
    ok = YES;
    for (int x = -0x20; x <= 0x1100; x++) if (!MKBurst(x)) ok = ok && ![h input:@"padBurst" x:x y:1446];
    for (NSNumber *x in @[@(X(1, 0, 5)), @(X(5, 13, 5)), @(X(7, 0, 0)), @(X(5, 7, 0)), @(X(5, 5, 7)), @(X(0, 5, 5)), @(0x555 + 0x1000), @(0x555 + 0x10000), @(0x555 - 0x1000), @INT_MAX, @INT_MIN])
        ok = ok && ![h input:@"padBurst" x:x.intValue y:1446];
    Spin(0.05);
    CHECK(ok && !w.events.count, "burst: gaps, keys 7 to 15, the packet's +8, more bits and negative x refused");
    ok = YES;
    for (NSNumber *y in @[@0, @1445, @1447, @-1446, @(1446 + 65536), @INT_MAX, @INT_MIN]) ok = ok && ![h input:@"padBurst" x:0x555 y:y.intValue];
    for (NSString *bad in @[@"padburst", @"PadBurst", @"padBurst ", @" padBurst", @"padBurst1", @"padBurst\n", @"padKey", @"burst"]) ok = ok && ![h input:bad x:0x555 y:1446];
    for (int x = 1; x <= 11; x++) ok = ok && ![h input:@"padBurst" x:x y:1446];
    __block BOOL other = YES;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ other = Burst(h, 5, 5, 5); dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Spin(0.05);
    CHECK(ok && !other && !w.events.count, "burst: other y, names, single key numbers and threads refused");

    // Modifiers, order and time.
    w.held = YES; ok = Burst(h, 5, 5, 5); Spin(0.2);
    ok = ok && !w.events.count && [[h valueForKey:@"_typing"] timeInterval] <= 0.005;
    w.held = NO; [h padTick];
    ok = ok && [Struck(w) isEqual:@"51 51 51"]; Spin(0.6);
    CHECK(ok && w.events.count == 6, "burst: waits for the modifiers, then all three at the first look, looked for every 5 ms, no repeat");
    [w.events removeAllObjects];
    w.held = YES; ok = Pad(h, 1) && Burst(h, 5, 6, 0) && Pad(h, 7) && Burst(h, 2, 3, 4) && Pad(h, 9); w.held = NO; Spin(0.05);
    CHECK(ok && [Struck(w) isEqual:Codes(@[@1, @5, @6, @7, @2, @3, @4, @9])], "burst: mixed with single keys, eight in all, everything in the order it came");
    [w.events removeAllObjects];
    w.held = YES; ok = Burst(h, 1, 1, 1) && Burst(h, 5, 5, 5) && !Burst(h, 4, 4, 4); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "burst: one that does not fit whole is refused whole, what waits is dropped");
    ok = Burst(h, 4, 4, 0); Spin(0.05);
    CHECK(ok && [Struck(w) isEqual:@"124 124"], "burst: the next one after a jam goes out alone");
    [w.events removeAllObjects];
    w.held = YES; ok = Burst(h, 5, 5, 5); Spin(0.6); w.held = NO; Spin(0.2);
    CHECK(ok && !w.events.count, "burst: modifiers held too long: dropped, no late send");
    w.held = YES; ok = Burst(h, 1, 1, 1); Spin(0.3); ok = ok && Burst(h, 5, 5, 5); Spin(0.25); w.held = NO; Spin(0.1);
    CHECK(ok && !w.events.count, "burst: first one ran out of time: the later one does not go alone");
    w.onPost = ^(NSUInteger n) { if (n == 2) ww.held = YES; };
    ok = Burst(h, 1, 2, 3); Spin(0.1);
    ok = ok && [Struck(w) isEqual:@"123"]; w.held = NO; Spin(0.05);
    CHECK(ok && [Struck(w) isEqual:@"123 125 126"], "burst: modifiers return inside it: the rest waits, then goes on in order");
    [w.events removeAllObjects];
    ok = Burst(h, 1, 2, 3); Spin(0.7); w.held = NO; Spin(0.1);
    CHECK(ok && [Struck(w) isEqual:@"123"], "burst: modifiers return and stay: the rest is dropped, no late send");
    w.onPost = nil; [w.events removeAllObjects];

    // A long repeat: a packet every 30 ms, its modifiers up only for a moment, now and then a single key.
    NSMutableArray<NSNumber *> *all = [NSMutableArray array];
    int before = w.full;
    double start = MKNow();
    ok = YES;
    for (int i = 0; i < 50; i++) {
        int a = 1 + i % 6, b = 1 + (i / 2) % 6, c = 1 + (i / 3) % 6;
        w.held = YES;
        if (i % 5 == 4) { ok = ok && Pad(h, a); [all addObject:@(a)]; }
        else { ok = ok && Burst(h, a, b, c); [all addObjectsFromArray:@[@(a), @(b), @(c)]]; }
        Spin(0.02); w.held = NO; Spin(0.01);
    }
    double took = MKNow() - start;
    Spin(0.05);
    CHECK(ok && all.count == 130 && [Struck(w) isEqual:Codes(all)], "repeat: 130 keys from 50 packets, none lost, doubled or out of order");
    printf("     %d full looks for 130 keys in %.1f s\n", w.full - before, took);
    CHECK(w.full - before >= 2 && w.full - before <= took / 0.3 + 2, "repeat: a full look at the app every 0.3 s at most, not for every key");
    [w.events removeAllObjects];

    // When a full look is repeated.
    void (^fresh)(void) = ^{ [h setValue:nil forKey:@"_padMark"]; ww.full = 0; };
    fresh(); ok = Burst(h, 5, 5, 5) && w.full == 1; [h padTick]; ok = ok && w.full == 1 && Burst(h, 5, 5, 5) && w.full == 1; [h padTick];
    ok = ok && w.full == 1 && w.events.count == 12;
    [h setValue:@(MKNow() - 0.31) forKey:@"_padLooked"]; ok = ok && Pad(h, 5) && w.full == 2; [h padTick]; ok = ok && w.full == 2;
    CHECK(ok, "full look: once for two bursts, again when it is old");
    for (int x = 7; x <= 9; x++) { fresh(); ok = ok && Pad(h, x) && Pad(h, 1) && w.full == 1; [h padTick]; ok = ok && w.full == 2; }
    CHECK(ok, "full look: again after return, esc and tab");
    fresh(); ok = Pad(h, 1) && w.full == 1; [h padTick]; ok = ok && [h input:@"tap" x:720 y:988]; Spin(0.08); ok = ok && Pad(h, 1) && w.full == 2; [h padTick];
    CHECK(ok, "full look: again after a click");
    fresh(); w.vague = YES; ok = Burst(h, 5, 5, 5); [h padTick]; w.vague = NO;
    CHECK(ok && w.full == 4, "full look: for every key while the mark cannot be read");
    fresh(); w.onKeyable = ^{ ww.windows++; }; ok = Pad(h, 1); w.onKeyable = nil; [h padTick];
    CHECK(ok && w.full == 2, "full look: again when something changed during the last one");
    [w.events removeAllObjects];
    fresh(); ok = Pad(h, 1); [h padTick]; w.windows++; ok = ok && Burst(h, 1, 1, 0) && w.full == 2; [h padTick];
    CHECK(ok && [Struck(w) isEqual:@"123 123 123"], "full look: a harmless new window costs one more, keys still go out");
    [w.events removeAllObjects];

    // Trouble at once, while waiting and between the keys of a burst.
    for (NSUInteger i = 0; i < Troubles().count; i++) {
        ok = Pad(h, 1); [h padTick]; [w.events removeAllObjects]; // the last full look was good
        Trouble(w, i, YES); ok = ok && !Burst(h, 5, 5, 5); Trouble(w, i, NO); Spin(0.05);
        w.held = YES; ok = ok && Burst(h, 5, 5, 5); Trouble(w, i, YES); Spin(0.06); Trouble(w, i, NO); w.held = NO; Spin(0.05);
        ok = ok && !w.events.count;
        w.onPost = ^(NSUInteger n) { if (n == 2) Trouble(ww, i, YES); };
        ok = ok && Burst(h, 5, 5, 5); [h padTick]; w.onPost = nil; Trouble(w, i, NO); Spin(0.1);
        CHECK(ok && [Struck(w) isEqual:@"51"], ([NSString stringWithFormat:@"burst, %@: refused at once, dropped while waiting, rest dropped after the first key, no resume", Troubles()[i]].UTF8String));
        [w.events removeAllObjects];
    }
    void (^dialog)(BOOL) = ^(BOOL on) { ww.dialog = on; ww.windows += on ? 1 : -1; };
    ok = Pad(h, 1); [h padTick]; [w.events removeAllObjects];
    dialog(YES); ok = ok && !Burst(h, 5, 5, 5); dialog(NO);
    w.held = YES; ok = ok && Burst(h, 5, 5, 5); dialog(YES); Spin(0.06); dialog(NO); w.held = NO; Spin(0.05);
    ok = ok && !w.events.count;
    w.onPost = ^(NSUInteger n) { if (n == 2) dialog(YES); };
    ok = ok && Burst(h, 5, 5, 5); [h padTick]; w.onPost = nil; dialog(NO); Spin(0.1);
    CHECK(ok && [Struck(w) isEqual:@"51"], "burst, dialog of the app right after a good full look: the same");
    [w.events removeAllObjects];

    // Together with other actions.
    w.held = YES; ok = Pad(h, 5) && ![h input:@"padBurst" x:X(5, 0, 5) y:1446]; w.held = NO; Spin(0.05);
    w.held = YES; ok = ok && Burst(h, 5, 5, 5) && !Pad(h, 19); w.held = NO; Spin(0.05);
    CHECK(ok && !w.events.count, "burst: a bad request drops what waits, both ways");
    w.field = @"field";
    w.held = YES; ok = Text(h, @"文") && !Burst(h, 5, 5, 5); w.held = NO; Spin(0.05);
    w.held = YES; ok = ok && Burst(h, 5, 5, 5) && !Text(h, @"文"); w.held = NO; Spin(0.05);
    CHECK(ok && !w.events.count, "burst and text together: neither is sent");
    w.held = YES; ok = Burst(h, 5, 5, 5) && [h input:@"tap" x:720 y:988] && !Burst(h, 5, 5, 5); w.held = NO; Spin(0.1);
    CHECK(ok && w.events.count == 2 && CGEventGetType((__bridge CGEventRef)w.events[0]) == kCGEventLeftMouseDown, "tap drops a waiting burst, burst refused while the button is held");
    [w.events removeAllObjects];
    ok = [h input:@"fastUp" x:720 y:988]; Spin(0.06);
    ok = ok && Burst(h, 2, 2, 0);
    NSUInteger n = w.events.count;
    int64_t phase = CGEventGetIntegerValueField((__bridge CGEventRef)w.events.lastObject, kCGScrollWheelEventScrollPhase);
    Spin(0.4);
    [w.events removeObjectsInRange:NSMakeRange(0, n)];
    CHECK(ok && n > 1 && phase == kCGScrollPhaseEnded && [Struck(w) isEqual:@"125 125"], "burst during a scroll: scroll ended first, then the keys");
    [w.events removeAllObjects];
    w.haasCode = 1;
    w.held = YES; ok = Pad(h, 10) && !Burst(h, 5, 5, 5); w.held = NO; Spin(0.05);
    w.held = YES; ok = ok && Burst(h, 5, 5, 5) && !Pad(h, 10) && h.lastHaasRefusal == 7; w.held = NO; Spin(0.05);
    CHECK(ok && !w.events.count && !w.asked.count, "burst and a Haas toggle together: neither goes out");
    w.held = YES; ok = Pad(h, 11) && Burst(h, 5, 5, 5); w.held = NO; Spin(0.05);
    CHECK(ok && [w.asked isEqual:@[@YES]] && [Struck(w) isEqual:@"51 51 51"], "burst while a Haas cancel waits: both go out");
    [w.events removeAllObjects];

    // The end.
    __weak MKHub *wh = h;
    w.onPost = ^(NSUInteger k) { if (k == 2) [wh stop]; };
    ok = Burst(h, 1, 1, 1); Spin(0.05);
    CHECK(ok && [Struck(w) isEqual:@"123"] && !Burst(h, 1, 1, 1) && w.raises == raises, "burst: stop inside it: rest dropped, then refused");
    w = [FakeWorld new]; h = Live(w);
    w.held = YES; ok = Burst(h, 1, 1, 1); [h stop]; w.held = NO; Spin(0.05);
    CHECK(ok && !w.events.count, "burst: stop drops a waiting one");
    w = [FakeWorld new];
    __weak MKHub *gone = nil;
    @autoreleasepool { MKHub *temp = Quiet(w); gone = temp; w.held = YES; Burst(temp, 1, 1, 1); temp = nil; }
    w.held = NO; Spin(0.05);
    CHECK(!gone && !w.events.count, "burst: released hub: nothing kept, nothing sent");
}

// The real quick and full looks over the fake tree.
static BOOL Marks(int node, NSString *key, id value) { // one change to a good tree must change the mark or make it unclear
    TreeWorld *t = Tree();
    id mark = [t keyMark];
    gTree[@(900000 + node)][key] = value;
    return mark && ![mark isEqual:[t keyMark]];
}
static NSDictionary *Window(int wid, int pid) { return @{ @"kCGWindowNumber": @(wid), @"kCGWindowOwnerPID": @(pid) }; }

static void TestMark(void) {
    TreeWorld *t = Tree();
    id mark = [t keyMark];
    BOOL ok = mark && [mark isEqual:[t keyMark]];
    gAbove = @[Window(5, 1), Window(6, 2)]; ok = ok && [mark isEqual:[t keyMark]];
    CHECK(ok, "mark: the same while nothing changes, windows of other apps do not matter");
    gAbove = @[Window(5, 1), Window(78, 900000)]; id more = [t keyMark]; ok = more && ![more isEqual:mark];
    gAbove = @[Window(5, 1), Window(79, 900000)]; ok = ok && [t keyMark] && ![[t keyMark] isEqual:more];
    CHECK(ok, "mark: another window of the app above the target changes it");
    CHECK(Marks(0, @"AXFocusedUIElement", Element(3)) && Marks(0, @"AXFocusedUIElement", nil) && Marks(2, @"AXSubrole", @"AXSearchField"), "mark: another focused element or kind changes it");
    t = Tree(); gAbove = nil; ok = ![t keyMark];
    t = Tree(); gSecure = YES; ok = ok && ![t keyMark]; gSecure = NO;
    gOnCopy = ^(NSString *key) { gSecure = YES; }; ok = ok && ![t keyMark]; gOnCopy = nil; gSecure = NO;
    for (NSArray *q in @[@[@0, @"AXFocusedUIElement", NSNull.null], @[@0, @"AXFocusedUIElement", @"x"], @[@2, @"AXSubrole", NSNull.null], @[@2, @"AXSubrole", @"AXSecureTextField"],
                         @[@2, @"AXContainsProtectedContent", @YES], @[@2, @"AXContainsProtectedContent", NSNull.null], @[@2, @"AXContainsProtectedContent", @"x"]]) {
        t = Tree();
        gTree[@(900000 + [q[0] intValue])][q[1]] = q[2];
        ok = ok && ![t keyMark];
    }
    CHECK(ok && ![[MKWorld new] keyMark], "mark: none with secure input, a password field, protected content, a failed query or no target");
    t = Tree(); mark = [t keyMark]; gTree[@900002][@"AXContainsProtectedContent"] = @NO;
    CHECK(mark && [mark isEqual:[t keyMark]], "mark: content reported as not protected is as good as nothing reported");
    t = Tree(); [gTree[@900000] removeObjectForKey:@"AXFocusedUIElement"];
    CHECK([t keyMark] && [[t keyMark] isEqual:[t keyMark]], "mark: also with no focused element reported, as in Rex");

    // An app with many windows and parts, asked for real.
    FakeWorld *w = [FakeWorld new];
    MKHub *h = Quiet(w);
    w.tree = Tree();
    NSMutableArray *parts = [NSMutableArray array], *windows = [NSMutableArray arrayWithObject:Element(1)];
    for (int i = 0; i < 200; i++) [parts addObject:Element(3)];
    for (int i = 0; i < 50; i++) [windows addObject:Element(4)];
    gTree[@900001][@"AXChildren"] = parts;
    gTree[@900000][@"AXWindows"] = windows;
    __block int asked = 0;
    gOnCopy = ^(NSString *key) { asked++; };
    ok = Burst(h, 5, 5, 5);
    int first = asked; asked = 0;
    [h padTick];
    int three = asked; asked = 0;
    ok = ok && Burst(h, 5, 5, 5); [h padTick];
    printf("     questions to the app: %d for the full look, then %d for 3 keys, %d for the next burst\n", first, three, asked);
    CHECK(ok && first > 300 && three <= 9 && asked <= 12 && w.events.count == 12, "mark: many windows and parts are asked about once, then three quick questions a key");
    gOnCopy = nil; [w.events removeAllObjects];

    // What the full look alone knows is found in time, whatever the last one said.
    static NSString *const names[6] = { @"sheet", @"modal window", @"dialog", @"password field", @"secure input", @"protected content in the same field" };
    for (int i = 0; i < 6; i++) {
        [w.events removeAllObjects];
        w.tree = Tree();
        ok = Pad(h, 5); [h padTick]; ok = ok && w.events.count == 2;
        w.onPost = ^(NSUInteger k) {
            if (k != 4) return;
            if (i == 0) gTree[@900003][@"AXRole"] = @"AXSheet";
            if (i == 1) gTree[@900004][@"AXModal"] = @YES;
            if (i == 2) gTree[@900004][@"AXSubrole"] = @"AXDialog";
            if (i < 3) gAbove = [gAbove arrayByAddingObject:Window(90, 900000)];
            if (i == 3) gTree[@900002][@"AXSubrole"] = @"AXSecureTextField";
            if (i == 4) gSecure = YES;
            if (i == 5) gTree[@900002][@"AXContainsProtectedContent"] = @YES;
        };
        ok = ok && Burst(h, 5, 5, 5); [h padTick]; w.onPost = nil;
        ok = ok && w.events.count == 4 && !Burst(h, 5, 5, 5) && !Pad(h, 5); gSecure = NO; Spin(0.05);
        CHECK(ok && [Struck(w) isEqual:@"51 51"], ([NSString stringWithFormat:@"real checks, %@ after the first key of a burst: rest dropped, next ones refused", names[i]].UTF8String));
    }
    w.tree = Tree(); [w.events removeAllObjects];
    ok = Pad(h, 5); [h padTick]; gTree[@900004][@"AXModal"] = @YES; // no window came or went
    [h setValue:@(MKNow() - 0.31) forKey:@"_padLooked"];
    CHECK(ok && !Pad(h, 5) && w.events.count == 2, "real checks, a window turns modal without a trace: noticed once the full look is 0.3 s old");
    [h stop];
}

// Something changes while the target is being asked, at each single question of a look. gOnCopy runs before the answer is
// read, so the answers before that question are out of date and the later ones are not.
static void TestLate(void) {
    FakeWorld *w = [FakeWorld new];
    MKHub *h = Quiet(w);
    __block int asked = 0, at = 0;
    __block double nap = 0;
    __block void (^change)(void) = nil;
    void (^watch)(NSString *) = ^(NSString *key) {
        if (++asked != at) return;
        if (nap > 0) [NSThread sleepForTimeInterval:nap];
        if (change) change();
    };
    CGRect was = w.now;
    void (^calm)(void) = ^{ // all is well again
        [h cancelText];
        gOnCopy = nil; gSlow = 0; w.onPost = nil; w.block = nil; w.held = NO; w.now = was;
        w.tree = Tree(); w.tree.asksFocus = YES;
        [w.events removeAllObjects];
        [h setValue:nil forKey:@"_padMark"]; [h setValue:@0 forKey:@"_padSteered"];
    };
    // Stage 0: the quick look before the first key. 1: the same, when it has to be a full one. 2: the look when the burst comes in.
    BOOL (^start)(int, int) = ^BOOL(int stage, int x) {
        calm();
        asked = 0;
        if (stage == 2) gOnCopy = watch;
        BOOL ok = Burst(h, x, x, x);
        if (stage == 1) [h setValue:@(MKNow() - 0.31) forKey:@"_padLooked"];
        if (stage < 2) { asked = 0; gOnCopy = watch; }
        return ok;
    };
    static NSString *const names[8] = { @"locked", @"another app in front", @"window moved", @"secure input", @"another window of the app has the focus",
                                        @"focus on a password field", @"the same field becomes protected", @"focus on another field" };
    static NSString *const stages[3] = { @"quick look", @"full look", @"first look" };
    for (int stage = 0; stage < 3; stage++) {
        __block int questions = 0;
        at = 0;
        BOOL ok = start(stage, 5);
        if (stage == 2) questions = asked;
        else w.onPost = ^(NSUInteger n) { if (n == 1) questions = asked; };
        [h padTick];
        CHECK(ok && [Struck(w) isEqual:@"51 51 51"] && (stage ? questions > 12 : questions == 4), ([NSString stringWithFormat:@"late, %@: nothing changes, all keys go out (%d questions)", stages[stage], questions].UTF8String));
        for (int i = 0; i < 8; i++) {
            change = ^{
                if (i == 0) w.block = @"lock";
                if (i == 1) w.tree.fronted.processIdentifier = 5;
                if (i == 2) w.now = CGRectOffset(was, 30, 0);
                if (i == 3) gSecure = YES;
                if (i == 4) gTree[@900000][@"AXFocusedWindow"] = Element(4);
                if (i == 5) gTree[@900003][@"AXSubrole"] = @"AXSecureTextField";
                if (i == 6) gTree[@900002][@"AXContainsProtectedContent"] = @YES;
                if (i == 5 || i == 7) gTree[@900000][@"AXFocusedUIElement"] = Element(3);
            };
            nap = i < 4 ? 0 : 0.11; // what the target app itself has to tell can only be noticed by another look
            ok = YES;
            // Before the first answer about the field nobody knows that it was another one a moment ago.
            for (at = stage == 2 && i == 7 ? 3 : 1; at <= questions; at++) {
                BOOL taken = start(stage, 5);
                ok = ok && (taken || stage == 2);
                [h padTick]; Spin(0.02);
                ok = ok && asked >= at && !w.events.count && ![h valueForKey:@"_keys"];
            }
            CHECK(ok, ([NSString stringWithFormat:@"late, %@, %@ during any one question: no key goes out", stages[stage], names[i]].UTF8String));
        }
    }

    // Late answers alone lose no key.
    change = nil; nap = 0.2;
    BOOL ok = YES;
    for (at = 1; at <= 4; at++) { ok = ok && start(0, 5); [h padTick]; ok = ok && !w.events.count; Spin(0.05); ok = ok && [Struck(w) isEqual:@"51 51 51"]; }
    CHECK(ok, "late, one answer takes 0.2 s and nothing changed: asked again, then all keys go out in order");
    at = 0; calm(); gSlow = 0.012; ok = Burst(h, 5, 5, 5); Spin(0.6);
    CHECK(ok && [Struck(w) isEqual:@"51 51 51"], "late, every answer takes 12 ms: a burst still goes out whole");
    calm(); gSlow = 0.03; ok = Pad(h, 5); Spin(0.6);
    CHECK(ok && [Struck(w) isEqual:@"51"], "late, every answer takes 30 ms: a key still goes out, once");

    // Focus moved by our own key, or not.
    for (int k = 0; k < 2; k++) {
        change = ^{ gTree[@900000][@"AXFocusedUIElement"] = Element(3); };
        nap = 0.11; at = 0; ok = start(0, k ? 5 : 2);
        w.onPost = ^(NSUInteger n) { if (n == 2) at = asked + 1; };
        [h padTick]; Spin(0.1);
        CHECK(ok && [Struck(w) isEqual:k ? @"51" : @"125 125 125"], k ? "late, focus moves after a backspace: rest dropped" : "late, an arrow moves the focus itself: the next arrows still go out");
    }
    change = nil;

    // The time of each key.
    nap = 0.6; at = 2; ok = start(0, 5); [h padTick]; Spin(0.05);
    CHECK(ok && !w.events.count, "late, time runs out during a question: dropped");
    nap = 1.6; at = 2; ok = !start(2, 5); Spin(0.05);
    CHECK(ok && !w.events.count, "late, the first look takes longer than a key may live: refused");
    nap = 1.2; at = 2; ok = start(2, 5); w.held = YES; Spin(0.4); w.held = NO; Spin(0.05);
    CHECK(ok && !w.events.count, "late, the time of the first look counts: nothing goes out 1.5 s after the tap");

    // Text: the lock comes while the field is being asked about.
    __block int questions = 0;
    at = 0; nap = 0;
    BOOL (^text)(void) = ^BOOL { calm(); BOOL good = Text(h, @"文"); asked = 0; gOnCopy = watch; return good; };
    ok = text(); w.onPost = ^(NSUInteger n) { if (n == 1) questions = asked; }; [h typeTick];
    ok = ok && questions > 12 && [Typed(w) isEqual:@"文"];
    for (int i = 0; i < 2; i++) {
        change = ^{ if (i) w.tree.fronted.processIdentifier = 5; else w.block = @"lock"; };
        for (at = 1; at <= questions; at++) { ok = ok && text(); [h typeTick]; ok = ok && !w.events.count && ![h valueForKey:@"_typing"]; }
    }
    CHECK(ok, "late, text: locked or another app in front during any one question: not typed");
    calm(); gSecure = NO;
    [h stop];
}

// ---- Haas requests
static void TestHaas(void) {
    FakeWorld *w = [FakeWorld new];
    w.field = nil;
    MKHub *h = Quiet(w);
    NSMutableArray<NSNumber *> *got = [NSMutableArray array];
    __block BOOL onMain = YES;
    void (^reply)(int) = ^(int code) { onMain = onMain && NSThread.isMainThread; [got addObject:@(code)]; };
    h.haasReply = reply;
    void (^clear)(void) = ^{ Spin(0.05); [got removeAllObjects]; [w.asked removeAllObjects]; [h setValue:@0 forKey:@"_toggled"]; };
    BOOL ok = YES;
    for (int code = 1; code <= 4; code++) for (int x = 10; x <= 11; x++) {
        w.haasCode = code;
        ok = ok && Pad(h, x) && !w.asked.count && !got.count;
        [h askTick];
        ok = ok && [w.asked isEqual:@[@(x == 11)]] && !got.count; // asked, the answer not from inside
        Spin(0.1);
        ok = ok && w.asked.count == 1 && [got isEqual:@[@(code)]];
        clear();
    }
    CHECK(ok && onMain, "haas: 10 toggles, 11 cancels, each result answered once, later, on the main thread");
    w.haasCode = 1;
    w.held = YES; ok = Pad(h, 10); Spin(0.2);
    ok = ok && !w.asked.count && !got.count;
    w.held = NO; Spin(0.7);
    CHECK(ok && [w.asked isEqual:@[@NO]] && [got isEqual:@[@1]], "haas: waits for the modifiers, then asked once");
    clear();
    for (int x = 10; x <= 11; x++) {
        w.held = YES; ok = Pad(h, x); Spin(0.15);
        ok = ok && !w.asked.count && !got.count;
        Spin(0.3);
        ok = ok && [w.asked isEqual:@[@(x == 11)]] && [got isEqual:@[@1]];
        Spin(0.6); w.held = NO; Spin(0.6);
        CHECK(ok && w.asked.count == 1 && got.count == 1, x == 10 ? "haas: modifiers never up: a short wait, then toggled once, no repeat" : "haas: modifiers never up: a short wait, then cancelled once, no repeat");
        clear();
    }
    for (int x = 10; x <= 11; x++) {
        w.held = YES; ok = Pad(h, x);
        [h setValue:@(MKNow() - 1.6) forKey:@"_haasSince"]; [h askTick]; w.held = NO; Spin(0.2);
        CHECK(ok && !w.asked.count && [got isEqual:@[@3]], x == 10 ? "haas: held up far too long: a late toggle is dropped" : "haas: held up far too long: a late cancel is dropped");
        clear();
    }
    [h askTick]; Spin(0.05);
    CHECK(!w.asked.count && !got.count, "haas: nothing waits: a tick asks nothing");

    // The target answers late. The time runs from the tap to after the last question.
    __block int looked = 0;
    __block double slow = 0;
    w.onTrouble = ^{ looked++; [NSThread sleepForTimeInterval:slow]; };
    ok = Pad(h, 10); [h setValue:@(MKNow() - 1.4) forKey:@"_haasSince"]; slow = 0.2; [h askTick]; slow = 0; Spin(0.2);
    CHECK(ok && looked == 2 && !w.asked.count && [got isEqual:@[@3]], "haas: time runs out during the last question: toggle dropped with 3, no repeat");
    clear(); looked = 0;
    slow = 0.8; ok = Pad(h, 10); [h askTick]; slow = 0; Spin(0.2);
    CHECK(ok && looked == 2 && !w.asked.count && [got isEqual:@[@3]], "haas: the first question counts too: two slow ones are too late together");
    clear(); looked = 0;
    slow = 0.4; ok = Pad(h, 10); [h askTick]; slow = 0; Spin(0.2);
    CHECK(ok && looked == 2 && [w.asked isEqual:@[@NO]] && [got isEqual:@[@1]], "haas: slow but in time: toggled once");
    clear(); w.onTrouble = nil;
    __weak FakeWorld *same = w;
    ok = Pad(h, 10); w.onTrouble = ^{ same.block = @"lock"; }; [h askTick]; w.onTrouble = nil; w.block = nil; Spin(0.2);
    CHECK(ok && !w.asked.count && [got isEqual:@[@6]], "haas: locked during the last question: 6, not asked, no resume");
    clear(); looked = 0;
    w.onTrouble = ^{ looked++; }; w.focusValue = 0; ok = Pad(h, 11); Spin(0.1); w.focusValue = 1; w.onTrouble = nil;
    CHECK(ok && !looked && [w.asked isEqual:@[@YES]] && [got isEqual:@[@1]], "haas: cancel asks the target nothing, so a slow one cannot hold it up");
    clear();

    // Toggle: 5 not in front, moved or closed, 6 dialog, protected or locked, at once and while waiting.
    int raises = w.raises;
    static const int codes[6] = { 5, 6, 6, 6, 5, 5 };
    for (NSUInteger i = 0; i < Troubles().count; i++) {
        int code = codes[i];
        ok = !h.lastHaasRefusal;
        Trouble(w, i, YES); ok = ok && !Pad(h, 10) && h.lastHaasRefusal == code; Trouble(w, i, NO); Spin(0.08);
        ok = ok && !got.count && !w.asked.count;
        w.held = YES; ok = ok && Pad(h, 10) && !h.lastHaasRefusal; Trouble(w, i, YES); Spin(0.06); Trouble(w, i, NO); w.held = NO; Spin(0.4);
        CHECK(ok && !w.asked.count && [got isEqual:@[@(code)]], ([NSString stringWithFormat:@"toggle, %@: NO with reason %d; while waiting: answered %d, never asked, no resume", Troubles()[i], code, code].UTF8String));
        clear();
    }
    // Cancel: only the lock stops it.
    for (NSUInteger i = 0; i < Troubles().count; i++) {
        BOOL lock = i == 3;
        Trouble(w, i, YES); ok = Pad(h, 11) == !lock && h.lastHaasRefusal == (lock ? 6 : 0); Spin(0.1); Trouble(w, i, NO);
        ok = ok && [got isEqual:lock ? @[] : @[@1]] && w.asked.count == got.count;
        clear();
        w.held = YES; ok = ok && Pad(h, 11); Trouble(w, i, YES); w.held = NO; Spin(0.1); Trouble(w, i, NO); Spin(0.1);
        ok = ok && [got isEqual:lock ? @[@6] : @[@1]] && w.asked.count == !lock && ![w.asked containsObject:@NO];
        CHECK(ok && w.raises == raises, ([NSString stringWithFormat:@"cancel, %@: %@", Troubles()[i], lock ? @"refused" : @"still goes out, once, as a cancel only"].UTF8String));
        clear();
    }

    // Reasons for a NO.
    ok = !Pad(h, 19) && !h.lastHaasRefusal && ![h input:@"padKey" x:10 y:0] && h.lastHaasRefusal == 3;
    ok = ok && Pad(h, 11) && !h.lastHaasRefusal && ![h input:@"padKey" x:11 y:1447] && h.lastHaasRefusal == 3;
    Spin(0.1); clear();
    w.secret = YES; ok = ok && !Pad(h, 10) && h.lastHaasRefusal == 6 && !Pad(h, 5) && h.lastHaasRefusal == 6; w.secret = NO;
    CHECK(ok && !w.events.count, "haas: reason 3 for anything else, 0 after a YES, not touched by keys");

    // Double taps and two things at once.
    w.held = YES; ok = Pad(h, 10) && !Pad(h, 10) && h.lastHaasRefusal == 7 && !Pad(h, 10); w.held = NO; Spin(0.1);
    CHECK(ok && [w.asked isEqual:@[@NO]] && [got isEqual:@[@1]], "haas: double tap while waiting: one request, one answer, reason 7");
    ok = !Pad(h, 10) && h.lastHaasRefusal == 7; Spin(0.1);
    ok = ok && w.asked.count == 1 && got.count == 1 && Pad(h, 11); Spin(0.1);
    CHECK(ok && [w.asked isEqual:(@[@NO, @YES])] && got.count == 2, "haas: second tap just after the toggle refused with 7, cancel is not");
    w.held = YES; ok = Pad(h, 11) && !Pad(h, 11) && h.lastHaasRefusal == 7; w.held = NO; Spin(0.1);
    CHECK(ok && w.asked.count == 3 && got.count == 3, "haas: double tap on cancel: one more request, reason 7");
    [w.asked removeLastObject]; [got removeLastObject];
    Spin(0.7);
    ok = Pad(h, 10); Spin(0.1);
    CHECK(ok && w.asked.count == 3 && got.count == 3, "haas: toggles again a little later");
    clear();
    w.haasCode = 2; ok = Pad(h, 10); Spin(0.06); w.haasCode = 1; ok = ok && Pad(h, 10); Spin(0.06);
    CHECK(ok && [got isEqual:(@[@2, @1])], "haas: a toggle that failed can be repeated at once");
    clear();
    w.busy = YES; ok = !Pad(h, 10) && h.lastHaasRefusal == 7 && !Pad(h, 11) && h.lastHaasRefusal == 7; w.busy = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && !got.count, "haas: refused with 7 while the last request is still running");
    w.held = YES; ok = Pad(h, 10) && Pad(h, 11); w.held = NO; Spin(0.5);
    CHECK(ok && [w.asked isEqual:@[@YES]] && [got isEqual:(@[@3, @1])], "haas: cancel while a toggle waits: only the cancel goes out, each answered once");
    clear();
    w.held = YES; ok = Pad(h, 11) && !Pad(h, 10) && h.lastHaasRefusal == 7; w.held = NO; Spin(0.5);
    CHECK(ok && [w.asked isEqual:@[@YES]] && [got isEqual:@[@1]], "haas: toggle while a cancel waits: only the cancel goes out");
    clear();
    w.held = YES; ok = Pad(h, 10) && !Pad(h, 7); w.held = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && !w.events.count && [got isEqual:@[@3]], "haas: return while a toggle waits: neither");
    clear();
    w.held = YES; ok = Pad(h, 7) && !Pad(h, 10) && h.lastHaasRefusal == 7; w.held = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && !w.events.count && !got.count, "haas: toggle while a key waits: neither, no answer");
    w.field = @"field";
    w.held = YES; ok = Text(h, @"文") && !Pad(h, 10) && h.lastHaasRefusal == 7; w.held = NO; Spin(0.1);
    ok = ok && !w.asked.count && !w.events.count && !got.count;
    w.held = YES; ok = ok && Pad(h, 10) && Text(h, @"文"); w.held = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && [Typed(w) isEqual:@"文"] && [got isEqual:@[@3]], "haas: toggle while text waits: neither; text drops a waiting toggle");
    clear(); [w.events removeAllObjects];
    ok = YES;
    for (int first = 0; first < 2; first++) { // keys and text wait for the modifiers as ever, whatever the cancel does
        w.held = YES; ok = ok && (first ? Pad(h, 7) : Text(h, @"文")) && Pad(h, 11); w.held = NO; Spin(0.1);
        ok = ok && [w.asked isEqual:@[@YES]] && [got isEqual:@[@1]] && !w.events.count;
        clear();
    }
    CHECK(ok, "haas: cancel while a key or text waits: those are dropped, the cancel goes out");
    w.held = YES; ok = Pad(h, 11) && Pad(h, 7); Spin(0.4);
    ok = ok && [w.asked isEqual:@[@YES]] && !w.events.count; w.held = NO; Spin(0.08);
    CHECK(ok && [Struck(w) isEqual:@"36"] && [got isEqual:@[@1]], "haas: key while a cancel waits: both go out, the key only once the modifiers are up");
    clear(); [w.events removeAllObjects];
    w.held = YES; ok = Pad(h, 11) && [h input:@"tap" x:720 y:988]; [h input:@"unknown" x:0 y:0]; w.held = NO; Spin(0.1);
    CHECK(ok && [w.asked isEqual:@[@YES]] && [got isEqual:@[@1]] && w.events.count == 2, "haas: other actions do not drop a waiting cancel");
    clear(); [w.events removeAllObjects];
    ok = [h input:@"tap" x:720 y:988] && !Pad(h, 10) && h.lastHaasRefusal == 7 && Pad(h, 11); Spin(0.1);
    CHECK(ok && [w.asked isEqual:@[@YES]] && w.events.count == 2, "haas: button held: toggle refused with 7, cancel goes out");
    clear(); [w.events removeAllObjects];
    CHECK(w.raises == raises, "haas: never raises the target");
    w.held = YES; ok = Pad(h, 10) && ![h input:@"padKey" x:0 y:1446]; w.held = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && [got isEqual:@[@3]], "haas: a bad request drops a waiting toggle, answered once");
    clear();
    w.held = YES; ok = Pad(h, 10) && [h input:@"tap" x:720 y:988]; w.held = NO; Spin(0.1);
    CHECK(ok && !w.asked.count && w.events.count == 2 && [got isEqual:@[@3]], "haas: tap drops a waiting toggle, answered once");
    clear(); [w.events removeAllObjects];

    // No answer after the end.
    ok = Pad(h, 10); [h askTick]; ok = ok && w.asked.count == 1; [h stop]; h.haasReply = reply; Spin(0.1);
    ok = ok && !got.count && !Pad(h, 10) && h.lastHaasRefusal == 3 && !Pad(h, 11) && h.lastHaasRefusal == 3; Spin(0.4);
    CHECK(ok && w.asked.count == 1 && !w.events.count, "haas: stopped between request and answer: silent, then refused with 3");
    for (int x = 10; x <= 11; x++) {
        w = [FakeWorld new]; h = Quiet(w); h.haasReply = reply;
        w.held = YES; ok = Pad(h, x); [h stop]; h.haasReply = reply; Spin(0.4); w.held = NO; Spin(0.1);
        CHECK(ok && !got.count && !w.asked.count, x == 10 ? "haas: stopped while a toggle waits: not asked, silent" : "haas: stopped while a cancel waits: not asked, silent");
    }
    w = [FakeWorld new]; h = Quiet(w); h.haasReply = reply;
    w.held = YES; ok = Pad(h, 10); w.gone = YES; [h check]; h.haasReply = reply; w.held = NO; Spin(0.1);
    CHECK(ok && !got.count && !w.asked.count, "haas: window closed while waiting: the error alone, no answer");
    w = [FakeWorld new]; w.haasCode = 1; h = Quiet(w);
    __weak MKHub *wh = h;
    h.haasReply = ^(int code) { [got addObject:@(code)]; [wh stop]; };
    ok = Pad(h, 10); Spin(0.1);
    CHECK(ok && [got isEqual:@[@1]] && !Pad(h, 10), "haas: stop from inside the answer");
    [got removeAllObjects];
    w = [FakeWorld new]; w.haasCode = 1; h = Quiet(w);
    ok = Pad(h, 10); Spin(0.1);
    CHECK(ok && w.asked.count == 1, "haas: works with nobody listening");
    [h stop];
    w = [FakeWorld new];
    __weak MKHub *gone = nil;
    @autoreleasepool { MKHub *temp = Quiet(w); gone = temp; temp.haasReply = reply; w.held = YES; Pad(temp, 10); temp = nil; }
    w.held = NO; Spin(0.1);
    CHECK(!gone && !w.asked.count && !got.count, "haas: released hub: not asked, silent");
}

static FakeRun *Run(NSURL *bundle, NSString *exe) {
    FakeRun *r = [FakeRun new];
    r.bundleIdentifier = @"dev.foxn2000.haas-dictation";
    r.processIdentifier = 4000000;
    r.bundleURL = bundle;
    r.executableURL = exe ? [bundle URLByAppendingPathComponent:exe] : nil;
    return r;
}

// An empty bundle in a temporary folder. Its "executables" hold no code and are never started.
static NSURL *Bundle(NSURL *folder, NSString *name, NSString *identifier) {
    NSURL *b = [folder URLByAppendingPathComponent:name], *mac = [b URLByAppendingPathComponent:@"Contents/MacOS"];
    [NSFileManager.defaultManager createDirectoryAtURL:mac withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{ @"CFBundleIdentifier": identifier, @"CFBundleExecutable": @"haas", @"CFBundlePackageType": @"APPL" }
        writeToURL:[b URLByAppendingPathComponent:@"Contents/Info.plist"] error:NULL];
    for (NSString *f in @[@"haas", @"helper"])
        [NSFileManager.defaultManager createFileAtPath:[mac URLByAppendingPathComponent:f].path contents:NSData.data attributes:@{ NSFilePosixPermissions: @0755 }];
    return b;
}

// The real MKWorld up to the launch itself, which StubTask only records.
static void TestHandover(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSString *haas = @"dev.foxn2000.haas-dictation", *exe = @"Contents/MacOS/haas";
    NSURL *good = Bundle(folder, @"Haas.app", haas);
    gTasks = [NSMutableArray array];
    TreeWorld *t = Tree();
    t.haasList = @[Run(good, exe)];
    BOOL ok = ![t haasBusy] && [t haas:NO] == 1 && gTasks.count == 1;
    StubTask *task = gTasks.lastObject;
    NSString *real = [good URLByAppendingPathComponent:exe].URLByResolvingSymlinksInPath.path;
    CHECK(ok && [task.executableURL.path isEqual:real] && [task.arguments isEqual:@[@"--toggle-transcription"]], "handover: the running app's own executable, one fixed argument");
    Class null = [NSFileHandle.fileHandleWithNullDevice class];
    CHECK([task.standardInput class] == null && [task.standardOutput class] == null && [task.standardError class] == null, "handover: input and output discarded");
    ok = [t haasBusy];
    [t setValue:@(MKNow() - 3.1) forKey:@"_handed"]; ok = ok && ![t haasBusy];
    [t setValue:@(MKNow()) forKey:@"_handed"]; ok = ok && [t haasBusy];
    task.running = NO; ok = ok && ![t haasBusy];
    CHECK(ok, "handover: busy while the call runs, but not for ever");
    ok = [t haas:YES] == 1 && gTasks.count == 2 && [gTasks[1].arguments isEqual:@[@"--cancel"]];
    CHECK(ok, "handover: cancel has its own fixed argument");
    gTasks[1].running = NO;
    gLaunchFails = YES; ok = [t haas:NO] == 4 && ![t haasBusy]; gLaunchFails = NO;
    CHECK(ok && gTasks.count == 2, "handover: failed launch reported, not busy");

    FakeRun *quit = Run(good, exe), *alike = Run(good, exe), *none = Run(good, exe);
    quit.terminated = YES; alike.bundleIdentifier = @"dev.foxn2000.haas-dictation.helper"; none.processIdentifier = -1;
    t.haasList = @[]; ok = [t haas:NO] == 2 && [t haas:YES] == 2;
    t.haasList = @[quit, alike, none]; ok = ok && [t haas:NO] == 2;
    CHECK(ok && gTasks.count == 2, "handover: not running, quit or another app: nothing is started");
    t.haasList = @[Run(good, exe), Run(good, exe)];
    CHECK([t haas:NO] == 3 && gTasks.count == 2, "handover: two running copies: refused");
    t.haasList = @[quit, Run(good, exe)];
    CHECK([t haas:NO] == 1 && gTasks.count == 3, "handover: a copy that has quit does not count");

    // Executables that are not the one the bundle names.
    NSURL *stranger = Bundle(folder, @"Other.app", @"org.example.other"), *odd = Bundle(folder, @"Link.app", haas);
    NSURL *plain = Bundle(folder, @"Plain.app", haas), *empty = Bundle(folder, @"Empty.app", haas);
    [files setAttributes:@{ NSFilePosixPermissions: @0644 } ofItemAtPath:[plain URLByAppendingPathComponent:exe].path error:NULL];
    [files removeItemAtURL:[empty URLByAppendingPathComponent:exe] error:NULL];
    [files removeItemAtURL:[odd URLByAppendingPathComponent:exe] error:NULL];
    [files createSymbolicLinkAtURL:[odd URLByAppendingPathComponent:exe] withDestinationURL:[stranger URLByAppendingPathComponent:exe] error:NULL];
    FakeRun *outside = Run(good, exe), *web = Run(good, exe);
    outside.executableURL = [stranger URLByAppendingPathComponent:exe];
    web.bundleURL = [NSURL URLWithString:@"https://example.invalid/Haas.app"];
    ok = YES;
    for (FakeRun *r in @[Run(good, @"Contents/MacOS/helper"), Run(good, nil), Run(nil, nil), outside, web, Run(stranger, exe), Run(odd, exe), Run(plain, exe), Run(empty, exe)]) {
        t.haasList = @[r];
        ok = ok && [t haas:NO] == 4;
    }
    CHECK(ok && gTasks.count == 3, "handover: helper, missing, foreign, linked or plain file: never started");
    NSURL *link = [folder URLByAppendingPathComponent:@"Alias.app"];
    [files createSymbolicLinkAtURL:link withDestinationURL:good error:NULL];
    t.haasList = @[Run(link, exe)];
    CHECK([t haas:NO] == 1 && [gTasks.lastObject.executableURL.path isEqual:real], "handover: a linked app folder leads to the real executable");
    [files removeItemAtURL:folder error:NULL];
}

static BOOL Unkeyable(int node, NSString *key, id value) { // one change to a good tree must refuse
    TreeWorld *w = Tree();
    BOOL before = [w keyable];
    gTree[@(900000 + node)][key] = value;
    return before && ![w keyable];
}

static void TestKeyable(void) {
    TreeWorld *t = Tree();
    BOOL ok = [t keyable];
    gTree[@900002][@"AXRole"] = @"AXWebArea"; ok = ok && [t keyable] && ![t editor];
    gTree[@900002] = [@{ @"wid": @77, @"AXRole": @"AXUnknown" } mutableCopy]; ok = ok && [t keyable] && ![t editor];
    [gTree[@900000] removeObjectForKey:@"AXFocusedUIElement"]; ok = ok && [t keyable] && ![t editor];
    CHECK(ok, "keyable: also with no text field, few details or no focused element reported, as in Rex");
    gSecure = YES; ok = ![t keyable]; gSecure = NO;
    t.focusValue = 0; ok = ok && ![t keyable]; t.focusValue = -1; ok = ok && ![t keyable];
    CHECK(ok, "keyable: secure event input, other focus");
    t = Tree(); ok = [t keyable]; [gTree[@900003] removeObjectForKey:@"AXRole"];
    CHECK(ok && ![t keyable] && ![t editor], "keyable: a part of the window without a role could be a sheet: refused, as for text");
    CHECK(Unkeyable(2, @"AXSubrole", @"AXSecureTextField") && Unkeyable(2, @"AXContainsProtectedContent", @YES), "keyable: password field, protected content");
    CHECK(Unkeyable(3, @"AXRole", @"AXSheet") && Unkeyable(4, @"AXModal", @YES) && Unkeyable(1, @"AXModal", @YES) && Unkeyable(4, @"AXSubrole", @"AXDialog"), "keyable: sheet, modal, dialog");
    CHECK(Unkeyable(2, @"AXWindow", Element(4)) && Unkeyable(0, @"AXFocusedUIElement", @"x") && Unkeyable(1, @"AXMinimized", @YES), "keyable: other window, malformed, minimized");
    ok = YES;
    for (NSArray *q in @[@[@0, @"AXFocusedUIElement"], @[@0, @"AXWindows"], @[@1, @"AXChildren"], @[@1, @"AXModal"], @[@4, @"AXSubrole"], @[@3, @"AXRole"],
                         @[@2, @"AXSubrole"], @[@2, @"AXWindow"], @[@2, @"AXContainsProtectedContent"]])
        ok = ok && Unkeyable([q[0] intValue], q[1], NSNull.null);
    CHECK(ok, "keyable: any failed query refuses");
}

// ---- whether a toggle may go to the target
static int Toggleable(int node, NSString *key, id value) { // the reason after one change to a good tree, nil removes; -1 if it was not good
    TreeWorld *w = Tree();
    w.asksFocus = YES;
    if ([w haasTrouble]) return -1;
    gTree[@(900000 + node)][key] = value;
    return [w haasTrouble];
}

// Claude as 0.4.2 refused it: few details, queries that fail, and a second window that calls itself a dialog.
static TreeWorld *Vague(void) {
    TreeWorld *t = Tree();
    t.asksFocus = YES;
    gTree[@900000][@"AXFocusedUIElement"] = NSNull.null;
    gTree[@900001] = [@{ @"wid": @77, @"AXChildren": @[Element(3), Element(5)] } mutableCopy];
    gTree[@900003] = [@{ @"AXRole": NSNull.null } mutableCopy];
    gTree[@900004] = [@{ @"wid": @78, @"AXSubrole": @"AXSystemDialog", @"AXModal": NSNull.null } mutableCopy];
    return t;
}

static void TestTrouble(void) {
    BOOL ok = YES;
    for (NSArray *q in @[@[@3, @"AXRole"], @[@4, @"AXSubrole"], @[@4, @"AXModal"], @[@0, @"AXWindows"], @[@1, @"AXChildren"], @[@1, @"AXModal"], @[@1, @"AXSubrole"],
                         @[@0, @"AXFocusedUIElement"], @[@2, @"AXWindow"], @[@2, @"AXSubrole"], @[@2, @"AXRole"], @[@2, @"AXContainsProtectedContent"]])
        ok = ok && !Toggleable([q[0] intValue], q[1], nil) && !Toggleable([q[0] intValue], q[1], NSNull.null) && !Toggleable([q[0] intValue], q[1], @"x");
    CHECK(ok, "toggle: optional details missing, failing or malformed: allowed");
    ok = YES;
    for (NSString *kind in @[@"AXDialog", @"AXSystemDialog", @"AXFloatingWindow", @"AXUnknown"]) ok = ok && !Toggleable(4, @"AXSubrole", kind);
    CHECK(ok && Unkeyable(4, @"AXSubrole", @"AXDialog"), "toggle: another window that calls itself a dialog: allowed, keys still refused");
    TreeWorld *t = Vague();
    CHECK(![t haasTrouble] && ![t keyable] && ![t editor], "toggle: all of that at once: allowed, keys and text still refused");

    CHECK(Toggleable(2, @"AXSubrole", @"AXSecureTextField") == 6 && Toggleable(2, @"AXContainsProtectedContent", @YES) == 6, "toggle: password field, protected content: 6");
    CHECK(Toggleable(3, @"AXRole", @"AXSheet") == 6 && Toggleable(1, @"AXModal", @YES) == 6 && Toggleable(4, @"AXModal", @YES) == 6, "toggle: sheet, modal window: 6");
    t = Vague(); gSecure = YES; ok = [t haasTrouble] == 6; gSecure = NO; ok = ok && ![t haasTrouble];
    gTree[@900005] = [@{ @"AXRole": @"AXSheet" } mutableCopy]; ok = ok && [t haasTrouble] == 6;
    CHECK(ok, "toggle: secure input and a sheet count with few details too: 6");
    ok = Toggleable(0, @"AXFocusedWindow", Element(4)) == 5 && Toggleable(0, @"AXFocusedWindow", nil) == 5 && Toggleable(0, @"AXFocusedWindow", NSNull.null) == 5;
    CHECK(ok && Toggleable(2, @"AXWindow", Element(4)) == 5 && Toggleable(1, @"wid", @79) == 5, "toggle: focus in another window or unknown: 5");
    t = Vague(); t.fronted.processIdentifier = 5; ok = [t haasTrouble] == 5;
    t.fronted.activationPolicy = NSApplicationActivationPolicyAccessory; ok = ok && [t haasTrouble] == 6;
    t.fronted = nil; ok = ok && [t haasTrouble] == 6;
    CHECK(ok, "toggle: another app in front 5, a system prompt or nothing 6");

    // Changes while the app is being asked.
    __block TreeWorld *u = Tree();
    u.asksFocus = YES;
    gOnCopy = ^(NSString *key) { if ([key isEqual:@"AXChildren"]) gTree[@900000][@"AXFocusedWindow"] = Element(4); };
    ok = [u haasTrouble] == 5;
    u = Tree(); u.asksFocus = YES;
    gOnCopy = ^(NSString *key) { if ([key isEqual:@"AXFocusedWindow"]) u.fronted.processIdentifier = 5; };
    ok = ok && [u haasTrouble] == 5;
    u = Tree(); u.asksFocus = YES;
    gOnCopy = ^(NSString *key) { if ([key isEqual:@"AXFocusedWindow"]) gSecure = YES; };
    ok = ok && [u haasTrouble] == 6;
    gOnCopy = nil; gSecure = NO;
    CHECK(ok, "toggle: focus, app or secure input changing during the check is noticed");
    t = Tree(); t.asksFocus = YES;
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 100; i++) [many addObject:Element(3)];
    gTree[@900001][@"AXChildren"] = many;
    gSlow = 0.03; double start = MKNow(); ok = ![t haasTrouble]; double took = MKNow() - start; gSlow = 0;
    CHECK(ok && took < 0.6, "toggle: a slow app with many parts does not hold things up");

    // The whole way, from the button to the request.
    FakeWorld *w = [FakeWorld new];
    w.haasCode = 1;
    MKHub *h = Quiet(w);
    w.tree = Vague();
    NSMutableArray<NSNumber *> *got = [NSMutableArray array];
    h.haasReply = ^(int code) { [got addObject:@(code)]; };
    w.held = YES; ok = !Pad(h, 7) && !Pad(h, 5) && !Text(h, @"文") && Pad(h, 10); Spin(0.8); w.held = NO; Spin(0.6);
    CHECK(ok && [w.asked isEqual:@[@NO]] && [got isEqual:@[@1]] && !w.events.count, "0.4.2 case, modifiers down as well: toggle goes out once, keys stay refused");
    [h setValue:@0 forKey:@"_toggled"];
    w.held = YES; ok = Pad(h, 10); gTree[@900000][@"AXFocusedWindow"] = Element(4); Spin(0.06);
    gTree[@900000][@"AXFocusedWindow"] = Element(1); w.held = NO; Spin(0.4);
    CHECK(ok && w.asked.count == 1 && [got isEqual:(@[@1, @5])], "0.4.2 case, focus leaves and returns while waiting: 5, not asked");
    gTree[@900005] = [@{ @"AXRole": @"AXSheet" } mutableCopy];
    ok = !Pad(h, 10) && h.lastHaasRefusal == 6 && Pad(h, 11); Spin(0.1);
    CHECK(ok && [w.asked isEqual:(@[@NO, @YES])], "0.4.2 case, sheet on the target: toggle refused with 6, cancel goes out");
    // The very last query to the app is the one that hangs, or the Mac is locked during it.
    [gTree removeObjectForKey:@900005]; [got removeAllObjects]; [w.asked removeAllObjects]; [h setValue:@0 forKey:@"_toggled"];
    ok = Pad(h, 10);
    gOnCopy = ^(NSString *key) { if ([key isEqual:@"AXFocusedWindow"]) [NSThread sleepForTimeInterval:1.6]; };
    [h askTick]; gOnCopy = nil; Spin(0.2);
    CHECK(ok && !w.asked.count && [got isEqual:@[@3]], "real checks, the last query hangs: toggle dropped with 3");
    [got removeAllObjects]; [w.asked removeAllObjects]; [h setValue:@0 forKey:@"_toggled"];
    ok = Pad(h, 10);
    gOnCopy = ^(NSString *key) { if ([key isEqual:@"AXFocusedWindow"]) w.block = @"lock"; };
    [h askTick]; gOnCopy = nil; w.block = nil; Spin(0.2);
    CHECK(ok && !w.asked.count && [got isEqual:@[@6]], "real checks, locked during the last query: 6, not asked");
    [h stop];
}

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
        CHECK(Text(h, @"窓"), "no text field reported, but a plain key reaches the target: accepted, as in Chrome, Electron and Rex"); Spin(0.1);
        CHECK([Typed(w) isEqualToString:@"窓"], "no text field reported: sent");
        [w.events removeAllObjects];
        w.secret = YES; ok = !Text(h, @"欄"); w.secret = NO;
        w.dialog = YES; ok = ok && !Text(h, @"欄"); w.dialog = NO;
        w.vague = YES; ok = ok && !Text(h, @"欄"); w.vague = NO;
        CHECK(ok && w.events.count == 0, "no text field and something protected, a dialog or an unclear mark: refused");
        w.held = YES; Text(h, @"欄"); w.secret = YES; w.held = NO; Spin(0.1); w.secret = NO;
        CHECK(w.events.count == 0, "no text field, turns protected while waiting: dropped");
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
        TestKeyable();
        TestPad();
        TestBurst();
        TestMark();
        TestLate();
        TestHaas();
        TestTrouble();
        TestHandover();
        CHECK(gPosts == 1, "pad: no key left through anything but the fake world");
        CHECK(gChanges == 0, "no AX change was attempted");
        printf("%d checks, %d failed\n", gCount, gFail);
    }
    return gFail ? 1 : 0;
}
