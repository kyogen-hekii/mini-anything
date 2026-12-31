// Offline tests. FakeWorld replaces every AX, capture and event-posting call; nothing real is touched.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>

// Records the window point given to each event, then passes it to the real function so its signature is exercised too.
static CGPoint gLocal;
static void StubSetPoint(CGEventRef e, CGPoint p) {
    gLocal = p;
    void (*real)(CGEventRef, CGPoint) = (void (*)(CGEventRef, CGPoint))dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
    if (real) real(e, p);
}
static BOOL RealPoint(CGEventRef e, CGPoint *out) { // NO when this macOS has no getter
    CGPoint (*real)(CGEventRef) = (CGPoint (*)(CGEventRef))dlsym(RTLD_DEFAULT, "CGEventGetWindowLocation");
    if (real) *out = real(e);
    return real != NULL;
}
static BOOL gNoSetter; // as on a macOS without the function. Only works until the Hub has found it once
static void *StubSym(void *handle, const char *name) {
    return strcmp(name, "CGEventSetWindowLocation") ? dlsym(handle, name) : gNoSetter ? NULL : (void *)StubSetPoint;
}
#define dlsym StubSym

static double gClock; // the Hub's time when set by hand, 0 for the real one
@interface NSProcessInfo (TestClock)
@property (readonly) NSTimeInterval testUptime;
@end
@implementation NSProcessInfo (TestClock)
- (NSTimeInterval)testUptime { return gClock > 0 ? gClock : self.systemUptime; }
@end
#define systemUptime testUptime
#import "Hub.m"
#undef systemUptime

static int gFail, gCount;
#define CHECK(ok, name) do { BOOL pass = (ok); gCount++; if (!pass) gFail++; printf("%s %s\n", pass ? "ok  " : "FAIL", name); } while (0)

static void Spin(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

static CGImageRef Solid(size_t w, size_t h) CF_RETURNS_RETAINED;
static CGImageRef Solid(size_t w, size_t h) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGImageRef i = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return i;
}

static int Red(CGImageRef image, int x, int y) { // top-left origin
    NSData *d = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    return ((const uint8_t *)d.bytes)[y * CGImageGetBytesPerRow(image) + x * 4 + 2];
}

@interface FakeWorld : MKWorld
@property CGRect now;
@property CGFloat minWidth;
@property int focusValue, raises, captures, ends;
@property BOOL covered, gone, captureFails;
@property BOOL active; // the app is in front although focusValue is 0: another of its windows has the focus
@property (copy) void (^onRaise)(FakeWorld *w);
@property NSString *block;
@property (copy) void (^image)(CGImageRef);
@property NSMutableArray *events;
@property NSMutableArray<NSValue *> *locals; // window point of each event, NAN when none was set
@property BOOL strict; // run the real attach:, which must refuse before any AX call
@property NSRunningApplication *process;
@end
@implementation FakeWorld
- (instancetype)init {
    if ((self = [super init])) { _now = CGRectMake(50, 60, 900, 700); _focusValue = 1; _events = [NSMutableArray array]; _locals = [NSMutableArray array]; }
    return self;
}
- (CGWindowID)wid { return 77; }
- (pid_t)pid { return 4000000; }
- (NSString *)blocked { return _block; }
- (NSArray<NSDictionary *> *)choices { return @[]; }
- (NSString *)attach:(NSDictionary *)choice { return _strict ? [super attach:choice] : nil; }
- (NSRunningApplication *)running:(pid_t)pid { return _process; }
- (BOOL)axFrame:(CGRect *)out { *out = _now; return !_gone; }
- (BOOL)cgFrame:(CGRect *)out { *out = _now; return !_gone; }
- (void)setFrame:(CGRect)r { r.size.width = fmax(r.size.width, _minWidth); _now = r; }
- (void)raise { _raises++; if (_onRaise) _onRaise(self); }
- (BOOL)frontmost { return _focusValue == 1 || _active; }
- (int)focus { return _focusValue; }
- (BOOL)clearAt:(CGPoint)p { return !_covered; }
- (void)post:(CGEventRef)e {
    [_events addObject:CFBridgingRelease(CGEventCreateCopy(e))];
    [_locals addObject:[NSValue valueWithPoint:gLocal]];
    gLocal = CGPointMake(NAN, NAN);
}
- (void)capture:(void (^)(CGImageRef))image fail:(void (^)(NSString *))fail {
    _captures++;
    if (_captureFails) { fail(@"x"); return; }
    self.image = image;
    CGImageRef i = Solid((size_t)_now.size.width * 2, (size_t)_now.size.height * 2);
    image(i);
    CGImageRelease(i);
}
- (void)endCapture { _ends++; }
@end

static const CGRect kOriginal = {{50, 60}, {900, 700}};
static int gFrames, gErrors;
static NSString *gQuality;

// Stands in for NSRunningApplication. The PID is above the system maximum, so it can never be a real process.
static const pid_t kPID = 4000000;
@interface FakeApp : NSObject
@property NSString *bundleIdentifier, *localizedName;
@property NSApplicationActivationPolicy activationPolicy;
@property pid_t processIdentifier;
@property (getter=isTerminated) BOOL terminated;
@property (getter=isHidden) BOOL hidden;
@end
@implementation FakeApp
@end

static FakeApp *Fake(NSString *bundle, NSString *name) {
    FakeApp *a = [FakeApp new];
    a.bundleIdentifier = bundle;
    a.localizedName = name;
    a.processIdentifier = kPID;
    return a;
}

static NSRunningApplication *Run(FakeApp *a) { return (NSRunningApplication *)(id)a; }

static CMSampleBufferRef Sample(uint8_t red, SCFrameStatus status) CF_RETURNS_RETAINED;
static CMSampleBufferRef Sample(uint8_t red, SCFrameStatus status) {
    CVPixelBufferRef px = NULL;
    CVPixelBufferCreate(NULL, 64, 64, kCVPixelFormatType_32BGRA, NULL, &px);
    CVPixelBufferLockBaseAddress(px, 0);
    uint8_t *base = CVPixelBufferGetBaseAddress(px);
    for (size_t y = 0; y < 64; y++) for (size_t x = 0; x < 64; x++) {
        uint8_t *q = base + y * CVPixelBufferGetBytesPerRow(px) + x * 4;
        q[0] = q[1] = 0; q[2] = red; q[3] = 255;
    }
    CVPixelBufferUnlockBaseAddress(px, 0);
    CMVideoFormatDescriptionRef format = NULL;
    CMVideoFormatDescriptionCreateForImageBuffer(NULL, px, &format);
    CMSampleTimingInfo time = {kCMTimeInvalid, kCMTimeZero, kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    CMSampleBufferCreateReadyWithImageBuffer(NULL, px, format, &time, &sample);
    CFMutableDictionaryRef info = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(CMSampleBufferGetSampleAttachmentsArray(sample, true), 0);
    CFDictionarySetValue(info, (__bridge const void *)SCStreamFrameInfoStatus, (__bridge const void *)@(status));
    CFRelease(format);
    CVPixelBufferRelease(px);
    return sample;
}

static void Push(MKSink *sink, uint8_t red, SCFrameStatus status) {
    SCStream *none = nil;
    CMSampleBufferRef s = Sample(red, status);
    [sink stream:none didOutputSampleBuffer:s ofType:SCStreamOutputTypeScreen];
    CFRelease(s);
}

static void TestIdentity(void) {
    NSString *rexID = @"org.example.rex";
    CHECK(MKRole(rexID, @"Rex", YES) == 1, "role: Rex by exact name");
    CHECK(!MKRole(rexID, @"rex", YES) && !MKRole(rexID, @"Rex ", YES) && !MKRole(rexID, @"Rex Helper", YES) && !MKRole(rexID, nil, YES), "role: near names rejected");
    CHECK(!MKRole(nil, @"Rex", YES) && !MKRole(@"", @"Rex", YES), "role: Rex without identifier rejected");
    CHECK(!MKRole(rexID, @"Rex", NO) && !MKRole(@"com.google.Chrome", @"Google Chrome", NO) && !MKRole(kMKClaudeID, @"Claude", NO), "role: only regular apps");
    BOOL chrome = YES;
    for (NSString *b in @[@"com.google.Chrome", @"com.google.Chrome.beta", @"com.google.Chrome.canary", @"com.google.Chrome.dev"])
        chrome = chrome && MKRole(b, @"Google Chrome", YES) == 2 && MKRole(b, @"Rex", YES) == 2;
    CHECK(chrome, "role: four Chrome variants, never Rex");
    CHECK(!MKRole(@"com.google.Chrome.app.abcdef", @"Rex", YES) && !MKRole(@"com.google.ChromeX", @"Rex", YES) &&
          !MKRole(@"com.google.chrome", @"Rex", YES), "role: other Chrome identifiers named Rex rejected");
    CHECK(MKRole(kMKClaudeID, @"Rex", YES) == 3 && MKRole(kMKClaudeID, nil, YES) == 3, "role: Claude by exact identifier");
    CHECK(!MKRole(@"com.anthropic.claudefordesktop.helper", @"Claude", YES) && !MKRole(rexID, @"Claude", YES) &&
          !MKRole(rexID, @"Google Chrome", YES) && !MKRole(@"com.anthropic.ClaudeForDesktop", @"Rex", YES), "role: look-alikes rejected");

    FakeApp *rex = Fake(rexID, @"Rex"), *hidden = Fake(rexID, @"Rex"), *quit = Fake(rexID, @"Rex"), *agent = Fake(rexID, @"Rex");
    hidden.hidden = YES;
    quit.terminated = YES;
    agent.activationPolicy = NSApplicationActivationPolicyAccessory;
    FakeApp *web = Fake(@"com.google.Chrome.app.abcdef", @"Rex"), *beta = Fake(@"com.google.Chrome.beta", @"Google Chrome Beta");
    FakeApp *claude = Fake(kMKClaudeID, @"Claude"), *other = Fake(@"com.apple.finder", @"Finder");
    NSArray *apps = @[other, claude, web, hidden, beta, quit, agent, rex];
    CHECK([MKCandidates(apps, 1) isEqual:@[rex]] && [MKCandidates(apps, 2) isEqual:@[beta]] && [MKCandidates(apps, 3) isEqual:@[claude]] &&
          MKCandidates(apps, 0).count == 0 && MKCandidates(apps, 4).count == 0, "candidates: one app per role, rest dropped");

    NSDictionary *pick = MKChoice(1, @"t", kPID, 77, rexID);
    CHECK([pick[@"bundleID"] isEqual:rexID] && [pick[@"pid"] intValue] == kPID && [pick[@"wid"] unsignedIntValue] == 77, "choice: identifier, PID and window pinned");
    CHECK(MKSame(pick, Run(rex)) && MKSame(MKChoice(2, @"t", kPID, 77, @"com.google.Chrome.beta"), Run(beta)) &&
          MKSame(MKChoice(3, @"t", kPID, 77, kMKClaudeID), Run(claude)), "pin: unchanged app accepted for each role");

    // The real attach: from here on. Every case must be refused by the identity check.
    NSString *refused = @"選んだアプリが見つかりません。選び直してください";
    FakeWorld *w = [FakeWorld new];
    w.strict = YES;
    w.process =Run(Fake(@"org.example.other", @"Rex"));
    CHECK([[w attach:pick] isEqual:refused], "attach: same name and PID, new identifier refused");
    w.process =Run(Fake(rexID, @"Rex2"));
    CHECK([[w attach:pick] isEqual:refused], "attach: renamed app refused");
    w.process =Run(quit);
    BOOL gone = [[w attach:pick] isEqual:refused];
    w.process =nil;
    CHECK(gone && [[w attach:pick] isEqual:refused], "attach: quit or missing app refused");
    w.process =Run(agent);
    CHECK([[w attach:pick] isEqual:refused], "attach: non-regular app refused");
    w.process =Run(rex);
    CHECK([[w attach:MKChoice(1, @"t", kPID + 1, 77, rexID)] isEqual:refused], "attach: other PID refused");
    CHECK([[w attach:MKChoice(2, @"t", kPID, 77, rexID)] isEqual:refused], "attach: other role refused");
    NSMutableDictionary *bare = [pick mutableCopy], *wrong = [pick mutableCopy];
    [bare removeObjectForKey:@"bundleID"];
    wrong[@"bundleID"] = @5;
    CHECK([[w attach:bare] isEqual:refused] && [[w attach:wrong] isEqual:refused], "attach: choice without identifier refused");
    CHECK([w attach:MKChoice(1, @"t", kPID, 0, rexID)] != nil, "attach: window 0 refused");
    w.process =Run(beta);
    CHECK([[w attach:MKChoice(2, @"t", kPID, 77, @"com.google.Chrome")] isEqual:refused], "attach: Chrome does not fall back to Beta");
}

static void TestLatest(void) {
    NSMutableArray<NSNumber *> *seen = [NSMutableArray array];
    MKSink *sink = [MKSink new];
    sink.image = ^(CGImageRef i) {
        usleep(20000); // slower than 60 fps
        int red = Red(i, 10, 10);
        @synchronized (seen) { [seen addObject:@(red)]; }
    };
    double t = MKNow();
    for (int i = 1; i <= 40; i++) Push(sink, (uint8_t)(i * 5), SCFrameStatusComplete);
    Push(sink, 255, SCFrameStatusIdle);
    t = MKNow() - t;
    Spin(0.5);
    @synchronized (seen) {
        printf("     40 frames pushed in %.1f ms, %lu drawn\n", t * 1000, (unsigned long)seen.count);
        CHECK(seen.count >= 1 && seen.count < 20 && seen.lastObject.intValue == 200, "capture: slow draw skips to the newest complete frame");
    }
    Push(sink, 90, SCFrameStatusComplete);
    Spin(0.2);
    @synchronized (seen) { CHECK(seen.lastObject.intValue == 90, "capture: resumes after going idle"); }
}

static MKHub *StartOn(FakeWorld *w, CGRect screen, double wait) {
    gFrames = gErrors = 0;
    gQuality = nil;
    gLocal = CGPointMake(NAN, NAN);
    MKHub *h = [[MKHub alloc] initWithWorld:w];
    [h begin:MKChoice(1, @"t", kPID, 77, @"org.example.rex") area:screen full:screen scale:2
       frame:^(CGImageRef p, NSString *q) {
           if (CGImageGetWidth(p) == 1440 && CGImageGetHeight(p) == 1976) gFrames++;
           gQuality = q;
       } error:^(NSString *m) { gErrors++; }];
    Spin(wait);
    return h;
}

static MKHub *Start(FakeWorld *w, double wait) { return StartOn(w, CGRectMake(0, 0, 1000, 1000), wait); }

static CGEventRef Event(FakeWorld *w, NSUInteger i) { return (__bridge CGEventRef)w.events[i]; }

static int ScrollSum(FakeWorld *w) {
    int sum = 0;
    for (id e in w.events) sum += (int)CGEventGetIntegerValueField((__bridge CGEventRef)e, kCGScrollWheelEventPointDeltaAxis1);
    return sum;
}

static BOOL Near(CGPoint a, CGPoint b) { return fabs(a.x - b.x) < 0.01 && fabs(a.y - b.y) < 0.01; }

static void Clear(FakeWorld *w) { [w.events removeAllObjects]; [w.locals removeAllObjects]; }

// One letter per event: B began, C changed, E ended with zero. "?" is anything else, including a wrong delta or phase.
static NSString *PhasesOn(FakeWorld *w, BOOL side) {
    NSMutableString *out = [NSMutableString string];
    for (id o in w.events) {
        CGEventRef e = (__bridge CGEventRef)o;
        int64_t d = CGEventGetIntegerValueField(e, side ? kCGScrollWheelEventPointDeltaAxis2 : kCGScrollWheelEventPointDeltaAxis1);
        NSEvent *n = CGEventGetType(e) == kCGEventScrollWheel ? [NSEvent eventWithCGEvent:e] : nil;
        BOOL ok = n && n.hasPreciseScrollingDeltas && n.momentumPhase == NSEventPhaseNone &&
                  (side ? n.scrollingDeltaX == d && n.scrollingDeltaY == 0 : n.scrollingDeltaY == d && n.scrollingDeltaX == 0) &&
                  fabs(CGEventGetDoubleValueField(e, side ? kCGScrollWheelEventFixedPtDeltaAxis2 : kCGScrollWheelEventFixedPtDeltaAxis1) - d / 10.0) < 0.001;
        NSString *s = !ok ? @"?" : n.phase == NSEventPhaseBegan && d ? @"B" : n.phase == NSEventPhaseChanged && d ? @"C" : n.phase == NSEventPhaseEnded && !d ? @"E" : @"?";
        [out appendString:s];
    }
    return out;
}
static NSString *Phases(FakeWorld *w) { return PhasesOn(w, NO); }

static BOOL Match(FakeWorld *w, NSString *pattern) {
    return [Phases(w) rangeOfString:[NSString stringWithFormat:@"^(%@)$", pattern] options:NSRegularExpressionSearch].location == 0;
}

// Every event is a plain scroll aimed at this global point, window point, window and process.
static BOOL Aimed(FakeWorld *w, CGPoint global, CGPoint local) {
    BOOL ok = w.events.count > 0;
    for (NSUInteger i = 0; i < w.events.count; i++) {
        CGEventRef e = Event(w, i);
        CGPoint real = local;
        ok = ok && Near(CGEventGetLocation(e), global) && Near(w.locals[i].pointValue, local);
        ok = ok && (!RealPoint(e, &real) || Near(real, local));
        ok = ok && CGEventGetIntegerValueField(e, kCGScrollWheelEventIsContinuous) == 1;
        ok = ok && CGEventGetIntegerValueField(e, kCGEventTargetUnixProcessID) == kPID && CGEventGetIntegerValueField(e, (CGEventField)51) == 77;
        ok = ok && !(CGEventGetFlags(e) & (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift | kCGEventFlagMaskCommand));
    }
    return ok;
}

// Exactly one down and one up of this button and nothing else, both aimed at this global point, window point, window and process.
static BOOL Pressed(FakeWorld *w, BOOL right, CGPoint global, CGPoint local) {
    BOOL ok = w.events.count == 2 && w.locals.count == 2;
    for (NSUInteger i = 0; ok && i < 2; i++) {
        CGEventRef e = Event(w, i);
        CGPoint real = local;
        ok = CGEventGetType(e) == (right ? (i ? kCGEventRightMouseUp : kCGEventRightMouseDown) : (i ? kCGEventLeftMouseUp : kCGEventLeftMouseDown));
        ok = ok && Near(CGEventGetLocation(e), global) && Near(w.locals[i].pointValue, local);
        ok = ok && (!RealPoint(e, &real) || Near(real, local));
        ok = ok && CGEventGetIntegerValueField(e, kCGMouseEventButtonNumber) == (right ? 1 : 0) && CGEventGetIntegerValueField(e, kCGMouseEventClickState) == 1;
        ok = ok && CGEventGetIntegerValueField(e, kCGEventTargetUnixProcessID) == kPID && CGEventGetIntegerValueField(e, (CGEventField)51) == 77;
        ok = ok && CGEventGetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer) == 77 &&
             CGEventGetIntegerValueField(e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent) == 77;
        ok = ok && !(CGEventGetFlags(e) & (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift | kCGEventFlagMaskCommand));
        if (!ok) printf("     event %lu: type %d at %.2f,%.2f window point %.2f,%.2f read back %.2f,%.2f\n", (unsigned long)i, (int)CGEventGetType(e),
                        CGEventGetLocation(e).x, CGEventGetLocation(e).y, w.locals[i].pointValue.x, w.locals[i].pointValue.y, real.x, real.y);
    }
    return ok;
}

// Must run before anything else finds the function.
static void TestNoSetter(void) {
    gNoSetter = YES;
    FakeWorld *w = [FakeWorld new];
    MKHub *h = Start(w, 1.0);
    BOOL ok = gFrames >= 1 && ![h input:@"tap" x:301 y:1503] && ![h input:@"right" x:301 y:1503];
    Spin(0.15);
    CHECK(ok && !w.events.count, "no window point function: left and right refused, nothing posted");
    gNoSetter = NO;
    ok = [h input:@"tap" x:301 y:1503];
    Spin(0.15);
    CHECK(ok && Pressed(w, NO, CGPointMake(290.75, 757.75), CGPointMake(150.75, 751.75)), "a refused press holds nothing: the next one goes out");
    [h stop];
}

static void TestButtons(void) {
    // The window points of pixels 301,1503 and 1397,288 are worked out by hand, not with MKMap.
    static const struct { const char *name; CGRect screen; CGFloat minWidth; CGRect window; CGPoint a, b; } c[] = {
        { "main display", {{0, 0}, {1000, 1000}}, 0, {{140, 6}, {720, 988}}, {150.75, 751.75}, {698.75, 144.25} },
        { "display left of and above the main one", {{-1500, -300}, {1000, 1000}}, 0, {{-1360, -294}, {720, 988}}, {150.75, 751.75}, {698.75, 144.25} },
        { "display right of and above the main one", {{1728, -1080}, {1920, 1080}}, 0, {{2328, -1034}, {720, 988}}, {150.75, 751.75}, {698.75, 144.25} },
        { "small window, scaled up", {{100, 37}, {1000, 600}}, 0, {{381, 37}, {437, 600}}, {91.56046, 456.52834}, {424.39715, 87.60121} },
        { "wide window, letterboxed", {{0, 0}, {1000, 1000}}, 900, {{50, 6}, {900, 988}}, {188.4375, 816.45920}, {873.4375, 57.18027} },
    };
    for (size_t i = 0; i < sizeof c / sizeof *c; i++) {
        FakeWorld *w = [FakeWorld new];
        w.minWidth = c[i].minWidth;
        MKHub *h = StartOn(w, c[i].screen, 1.0);
        CGPoint o = c[i].window.origin;
        BOOL ok = CGRectEqualToRect(w.now, c[i].window);
        printf("     %s, window at %.0f,%.0f, %.0fx%.0f\n", c[i].name, o.x, o.y, c[i].window.size.width, c[i].window.size.height);
        CHECK(ok, "buttons: window where expected");
        for (int k = 0; k < 4; k++) {
            BOOL right = k & 1;
            CGPoint local = k < 2 ? c[i].a : c[i].b, global = CGPointMake(o.x + local.x, o.y + local.y);
            Clear(w);
            ok = [h input:right ? @"right" : @"tap" x:k < 2 ? 301 : 1397 y:k < 2 ? 1503 : 288] && w.events.count == 1;
            Spin(0.15);
            CHECK(ok && CGRectContainsPoint(w.now, global) && Pressed(w, right, global, local),
                  ((const char *[]){"left, low on the left side", "right, low on the left side", "left, high on the right side", "right, high on the right side"})[k]);
        }

        // Released by stop, with the window moved, covered and out of focus by then: still the point and window that were pressed.
        BOOL right = i & 1;
        Clear(w);
        ok = [h input:right ? @"right" : @"tap" x:301 y:1503] && w.events.count == 1;
        w.now = CGRectOffset(w.now, 40, -25); w.covered = YES; w.focusValue = 0;
        [h stop];
        ok = ok && Pressed(w, right, CGPointMake(o.x + c[i].a.x, o.y + c[i].a.y), c[i].a);
        Spin(0.15);
        CHECK(ok && w.events.count == 2, right ? "right, released by stop: where it was pressed, once" : "left, released by stop: where it was pressed, once");
    }

    FakeWorld *w = [FakeWorld new];
    MKHub *h = StartOn(w, CGRectMake(-1500, -300, 1000, 1000), 1.0); // window at -1360,-294, 720x988
    const CGPoint bad[] = { {-1361, 695}, {-1360.01, 0}, {-640, 0}, {-1000, -294.01}, {-1000, 694}, {150.75, 751.75}, {NAN, 0}, {-1000, NAN}, {INFINITY, 0}, {-1000, -INFINITY} };
    BOOL ok = YES;
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) ok = ok && ![h press:bad[i] right:NO] && ![h press:bad[i] right:YES];
    Spin(0.15);
    CHECK(ok && !w.events.count, "points outside the window or not numbers: never pressed");
    CGRect was = w.now;
    for (NSString *action in @[ @"tap", @"right" ]) {
        w.focusValue = -1; ok = ok && ![h input:action x:301 y:1503]; w.focusValue = 1;
        w.covered = YES; ok = ok && ![h input:action x:301 y:1503]; w.covered = NO;
        w.now = CGRectOffset(was, 30, 0); ok = ok && ![h input:action x:301 y:1503]; w.now = was;
        w.block = @"lock"; ok = ok && ![h input:action x:301 y:1503]; w.block = nil;
    }
    Spin(0.15);
    CHECK(ok && !w.events.count, "left and right refused: dialog, covered, moved, locked");
    ok = [h input:@"right" x:301 y:1503];
    Spin(0.15);
    CHECK(ok && Pressed(w, YES, CGPointMake(-1209.25, 457.75), CGPointMake(150.75, 751.75)), "after the refusals: pressed as usual");
    [h stop];
}

static void TestScroll(void) {
    CGPoint real;
    id blank = CFBridgingRelease(CGEventCreate(NULL));
    printf("     window point %s\n", RealPoint((__bridge CGEventRef)blank, &real) ? "is also read back from the event" : "getter missing, only the call is checked");
    FakeWorld *w = [FakeWorld new];
    MKHub *h = Start(w, 1.0);
    CHECK(h.scrollStatus == nil, "status: nil before the first scroll");
    BOOL ok = [h input:@"down" x:720 y:988] && [h.scrollStatus isEqual:@"送信待ち"] && w.events.count == 0;
    CHECK(ok, "scroll: accepted, pending, nothing posted yet");
    Spin(0.06);
    CHECK([h.scrollStatus isEqual:@"送信中"], "status: posting");
    Spin(0.4);
    CHECK(Match(w, @"BC+E") && ScrollSum(w) == -160, "scroll: one begin, changes, one zero end, exact total");
    CHECK(Aimed(w, CGPointMake(500.25, 500.25), CGPointMake(360.25, 494.25)), "scroll: point, window point, window, process, no modifiers");
    CHECK([h.scrollStatus isEqual:@"送信済み（動いたかは未確認）"], "status: posted, movement not claimed");
    NSUInteger n = w.events.count;
    Spin(0.4);
    CHECK(w.events.count == n, "scroll: nothing after the end");
    Clear(w);
    [h input:@"tap" x:720 y:988];
    ok = ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:@"拒否：ボタンを操作中です"];
    Spin(0.15);
    CHECK(ok && Pressed(w, NO, CGPointMake(500.25, 500.25), CGPointMake(360.25, 494.25)), "tap: aimed like the scroll, scroll refused while held");

    // Same place: one gesture. Another place: a new one.
    Clear(w);
    [h input:@"up" x:720 y:988]; [h input:@"up" x:720 y:988]; Spin(0.4);
    CHECK(Match(w, @"BC+E") && ScrollSum(w) == 320, "repeat at the same place: one gesture, summed");
    Clear(w);
    [h input:@"fastUp" x:720 y:988]; Spin(0.06);
    int up = ScrollSum(w);
    [h input:@"down" x:720 y:988]; Spin(0.4);
    CHECK(up > 0 && Match(w, @"BC+E") && ScrollSum(w) == up - 160, "reverse: old rest dropped, one end");
    Clear(w);
    [h input:@"up" x:720 y:988]; Spin(0.06);
    int part = ScrollSum(w);
    [h input:@"up" x:720 y:1200]; Spin(0.4);
    CHECK(part > 0 && part < 160 && Match(w, @"BC*EBC+E") && ScrollSum(w) == part + 160 && Near(CGEventGetLocation(Event(w, 0)), CGPointMake(500.25, 500.25)) &&
          Near(w.locals.lastObject.pointValue, CGPointMake(360.25, 600.25)), "another place: first gesture ended where it began, old rest dropped, then a new one");
    Clear(w);
    [h input:@"fastUp" x:720 y:988]; Spin(0.06); [h input:@"tap" x:720 y:988];
    ok = [h.scrollStatus isEqual:@"中断（一部送信済み）：別の操作がありました"];
    Spin(0.15);
    n = w.events.count;
    CHECK(ok && n > 3 && CGEventGetType(Event(w, n - 1)) == kCGEventLeftMouseUp && CGEventGetType(Event(w, n - 2)) == kCGEventLeftMouseDown, "tap during scroll: down, up");
    [w.events removeObjectsInRange:NSMakeRange(n - 2, 2)];
    CHECK(Match(w, @"BC*E") && ScrollSum(w) < 590, "tap during scroll: ended once first, rest dropped");

    // Any doubt during the motion: silence, even after the doubt is gone.
    NSString *front = @"対象ウィンドウが前面にありません", *cover = @"別の表示が重なっています", *state = @"ウィンドウの状態を確認できません";
    int raises = w.raises;
    [[h valueForKey:@"_health"] invalidate]; // it would end the hub on a move or lock; here the tick alone must notice
    for (int i = 0; i < 6; i++) {
        BOOL began = i != 5; // the last one is lost before the first tick
        CGRect was = w.now;
        Clear(w);
        ok = [h input:@"fastDown" x:720 y:988];
        if (began) Spin(0.06);
        n = w.events.count;
        if (i == 0 || i == 5) w.focusValue = 0;
        if (i == 1) w.focusValue = -1;
        if (i == 2) w.covered = YES;
        if (i == 3) w.now = CGRectOffset(was, 30, 0);
        if (i == 4) w.block = @"lock";
        Spin(0.04);
        w.focusValue = 1; w.covered = NO; w.now = was; w.block = nil;
        Spin(0.4);
        NSString *want = [NSString stringWithFormat:@"中断（%@）：%@", began ? @"一部送信済み" : @"未送信", i == 2 ? cover : i == 3 || i == 4 ? state : front];
        ok = ok && w.events.count == n && (began ? Match(w, @"BC*") : n == 0) && [h.scrollStatus isEqual:want];
        CHECK(ok, ((const char *[]){"focus lost: stops, no end, no resume", "system dialog: stops", "covered: stops", "moved: stops", "locked: stops",
                                    "focus lost before the first tick: nothing posted"})[i]);
    }
    CHECK(w.raises == raises, "interruption never raises the target");

    // Refusals post nothing.
    Clear(w);
    w.focusValue = 0; ok = ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:[@"拒否：" stringByAppendingString:front]];
    w.focusValue = -1; ok = ok && ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:[@"拒否：" stringByAppendingString:front]];
    w.focusValue = 1; w.covered = YES; ok = ok && ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:[@"拒否：" stringByAppendingString:cover]];
    w.covered = NO; w.block = @"lock"; ok = ok && ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:[@"拒否：" stringByAppendingString:state]];
    w.block = nil; ok = ok && ![h input:@"up" x:1440 y:988] && [h.scrollStatus isEqual:@"拒否：操作できない位置です"];
    Spin(0.3);
    CHECK(ok && w.events.count == 0, "refused: unfocused, dialog, covered, locked, outside");

    [h input:@"fastUp" x:720 y:988]; Spin(0.06); [h stop];
    ok = Match(w, @"BC*E") && [h.scrollStatus isEqual:@"中断（一部送信済み）：接続を停止しました"];
    n = w.events.count;
    ok = ok && ![h input:@"up" x:720 y:988] && [h.scrollStatus isEqual:@"拒否：接続中ではありません"];
    Spin(0.3);
    CHECK(ok && w.events.count == n, "stop: ended once, then refused");
    w = [FakeWorld new];
    h = Start(w, 1.0);
    [h input:@"fastUp" x:720 y:988]; Spin(0.06); w.focusValue = 0; [h stop]; Spin(0.2);
    CHECK(Match(w, @"BC*"), "stop while unfocused: no end");

    // Displays left of and above the main one have negative global coordinates.
    w = [FakeWorld new];
    h = StartOn(w, CGRectMake(-1500, -300, 1000, 1000), 1.0);
    [h input:@"up" x:720 y:988]; Spin(0.4);
    CHECK(CGPointEqualToPoint(w.now.origin, CGPointMake(-1360, -294)) && Match(w, @"BC+E") && ScrollSum(w) == 160 &&
          Aimed(w, CGPointMake(-999.75, 200.25), CGPointMake(360.25, 494.25)), "negative display: window point stays positive and exact");
    [h stop];
}

static int Delta(FakeWorld *w, NSUInteger i) { return (int)CGEventGetIntegerValueField(Event(w, i), kCGScrollWheelEventPointDeltaAxis1); }

#define kMoved (kMKFlowTime + 0.045)              // all of a packet is posted, its gesture still open
#define kDone (kMKFlowTime + kMKFlowWait + 0.125) // its gesture is closed too

// Speeds are per tick, 1 being even. join is the slowest tick in which a packet came, low the slowest of the others, high
// the fastest of all.
typedef struct { double low, high, join, left, over; int still, ticks; } Pace;

static double Curve(double t, double even) { // MKGlide for any timing
    double speed = 2 / (1 + even);
    t = fmin(1, fmax(0, t));
    return t < even ? speed * t : 1 - speed * (1 - t) * (1 - t) / (2 * (1 - even));
}

// Packets this far apart in one direction, seen at exact 60 Hz ticks. The arithmetic runs for any timing; with a Hub,
// its real input: and scrollTick run beside it on a hand-set clock and must post the same at every tick. The Hub always gets
// a packet at the packet's own time; "on" is whether the motion then goes on from the tick before it, as the Hub's does, and
// whether the first packet starts kMKLead back. The run loop never runs here, so the Hub's early tick stays out: see TestFirst.
static Pace Train(double gap, double time, double flat, BOOL on, MKHub *h, FakeWorld *w, BOOL *ok) {
    static const int packets = 40, warm = 5, size = 216; // flow15 in points
    Pace r = { .low = 1e9, .join = 1e9 };
    double start = MKNow(), total = 0, began = 0, even = size / (gap * 60), end = (packets - 1) * gap, closed = 0;
    int fed = 0, sent = 0, sum = 0;
    if (h) Clear(w);
    for (int k = 1; k / 60.0 < end + 0.5; k++) {
        double now = start + k / 60.0;
        BOOL joined = NO;
        for (; fed < packets && fed * gap < k / 60.0 - 1e-9; fed++) {
            joined = YES;
            if (fed > warm) r.left = fmax(r.left, (double)(fed * size - sum) / size);
            total = fmin(1200, total - sent + size);
            sent = 0;
            double at = start + fed * gap, tick = start + (k - 1) / 60.0;
            began = on && !fed ? at - kMKLead : on && sum && at - began < time ? fmax(tick, at - 1 / 60.0) : at;
            if (h) { gClock = at; *ok = *ok && [h input:@"flow15" x:765 y:1049]; }
        }
        int want = (int)lround(total * Curve((now - began) / time, flat / time)), d = want - sent;
        sent = want;
        sum += d;
        if (h && !closed) {
            gClock = now;
            [h scrollTick];
            *ok = *ok && ScrollSum(w) == sum;
            if (Match(w, @"BC*E")) closed = k / 60.0 - end;
        }
        if (d) r.over = k / 60.0 - end;
        if (fed <= warm || fed == packets) continue;
        r.ticks++;
        r.still += !d;
        if (joined) r.join = fmin(r.join, d / even);
        else r.low = fmin(r.low, d / even);
        r.high = fmax(r.high, d / even);
    }
    gClock = 0;
    double frame = 1 / 60.0 + 1e-9;
    if (h) *ok = *ok && sum == packets * size && Match(w, @"BC+E") && r.over <= time + frame && closed > 0 && closed <= time + kMKFlowWait + frame;
    return r;
}

static void Show(const char *name, Pace r) {
    printf("       %s speed %3.0f to %3.0f%%, where a packet joins from %3.0f%%, still %d of %d ticks, leftover %4.1f%% of a packet, over %3.0f ms after the last\n",
           name, r.low * 100, r.high * 100, r.join * 100, r.still, r.ticks, r.left * 100, r.over * 1000);
}

// The first tick after a second packet, on a hand-set clock: how far back the motion starts, and what it takes over.
static void TestJoin(MKHub *h, FakeWorld *w) {
    static const struct { const char *name; __unsafe_unretained NSString *first, *second; int x, ticks, size; double wait, back; BOOL rest; } c[] = {
        { "join, same way: goes on from the last tick", @"flow15", @"flow15", 765, 3, 216, 0.010, 0.010, YES },
        { "join after a late tick: from one frame ago at most", @"flow15", @"flow15", 765, 3, 216, 0.080, 1 / 60.0, YES },
        { "join, all moved but still open: starts now, no jump", @"flow15", @"flow15", 765, 11, 216, 0.010, 0, YES },
        { "join, reversed: starts now, no jump", @"flow15", @"flow7", 765, 3, -216, 0.010, 0, NO },
        { "join, another pane: starts now, no jump", @"flow15", @"flow15", 1100, 3, 216, 0.010, 0, NO },
        { "join of old scrolls: starts now, as before", @"up", @"up", 765, 3, 160, 0.010, 0, YES },
        { "old scroll after flow: starts now, as before", @"flow15", @"up", 765, 3, 160, 0.010, 0, NO },
    };
    for (size_t i = 0; i < sizeof c / sizeof *c; i++) {
        Clear(w);
        double t = gClock = MKNow(), since = 0.005;
        BOOL ok = [h input:c[i].first x:765 y:1049];
        for (int k = 1; k <= c[i].ticks; k++) { gClock = t + k / 60.0; [h scrollTick]; }
        int before = ScrollSum(w), first = [c[i].first isEqual:@"up"] ? 160 : 216, total = c[i].size + (c[i].rest ? first - before : 0);
        gClock += c[i].wait;
        ok = ok && before > 0 && [h input:c[i].second x:c[i].x y:1049] && ScrollSum(w) == before;
        gClock += since;
        [h scrollTick];
        double age = c[i].back + since;
        int d = ScrollSum(w) - before, want = (int)lround(total * ([c[i].second isEqual:@"up"] ? MKEase(age / 0.18) : MKGlide(age / kMKFlowTime)));
        t = gClock;
        for (int k = 1; k <= 30; k++) { gClock = t + k / 60.0; [h scrollTick]; }
        gClock = 0;
        if (d != want) printf("     moved %d, not %d\n", d, want);
        CHECK(ok && d == want && ScrollSum(w) == before + total && [Phases(w) hasSuffix:@"E"], c[i].name);
    }
}

// Smooth scroll. 765,1049 is the center of grid cell 8,8.
static void TestFlow(void) {
    const double even = kMKFlowEven / kMKFlowTime;
    double worst = 0, step = 1.0 / 75, speed = 2 / (1 + even), last = 0;
    BOOL ok = MKGlide(0) == 0 && MKGlide(1) == 1 && MKGlide(9) == 1 && MKGlide(-1) == 0;
    for (int i = 1; i <= 75; i++) {
        double g = MKGlide(i * step), d = g - last;
        ok = ok && d > 0;
        if (i * step <= even + 1e-9) worst = fmax(worst, fabs(d - step * speed)); else ok = ok && d < step * speed;
        last = g;
    }
    CHECK(ok && worst < 1e-9, "glide: even for the first part, then slows, ends exactly");

    FakeWorld *w = [FakeWorld new];
    MKHub *h = Start(w, 1.0);
    for (NSNumber *n in @[ @0.112, @0.120, @0.128, @0.140 ]) {
        double gap = n.doubleValue;
        ok = YES;
        Pace old = Train(gap, 0.150, 0.130, NO, nil, nil, NULL), now = Train(gap, kMKFlowTime, kMKFlowEven, YES, h, w, &ok);
        printf("     packets every %.0f ms\n", gap * 1000);
        Show("before", old); Show("after ", now);
        CHECK(ok, "steady train: one gesture, exact total, over in time");
        CHECK(!now.still && now.low > 0.85 && now.high < 1.25 && now.left < 0.5, "steady train: no stall or slowdown between packets, nothing piles up");
        CHECK(now.join > 0.8 && old.join < 0.8, "steady train: no slowdown where a packet joins, unlike before");
    }
    TestJoin(h, w);
    static const int size[8] = { 12, 24, 48, 80, 128, 192, 288, 432 };
    ok = YES;
    for (int i = 0; i < 16; i++) { // 720x988 points show 1440x1976 pixels, so a point is two pixels
        Clear(w);
        ok = ok && [h input:[NSString stringWithFormat:@"flow%d", i] x:765 y:1049];
        Spin(kDone);
        BOOL right = ScrollSum(w) == (i < 8 ? -size[i & 7] : size[i & 7]) / 2 && Match(w, @"BC*E");
        if (!right) printf("     flow%d gave %d %s\n", i, ScrollSum(w), Phases(w).UTF8String);
        ok = ok && right && [h.scrollStatus isEqual:@"送信済み（動いたかは未確認）"];
    }
    CHECK(ok, "flow: 16 steps, exact points, 0-7 later, 8-15 earlier, one gesture each");
    CHECK(Aimed(w, CGPointMake(522.75, 530.75), CGPointMake(382.75, 524.75)), "flow: window, process, point, no modifiers");

    Clear(w);
    ok = YES;
    for (NSString *bad in @[ @"flow", @"flow16", @"flow00", @"flow01", @"flow-1", @"flow+1", @"flow1 ", @" flow1", @"flow1\n", @"Flow1", @"FLOW1",
                             @"flow1.0", @"flow１", @"flow1x", @"flow\0001", @"flow100" ]) ok = ok && ![h input:bad x:765 y:1049];
    ok = ok && ![h input:@"flow1" x:1440 y:0] && ![h input:@"flow1" x:0 y:-1];
    Spin(0.2);
    CHECK(ok && w.events.count == 0, "flow: only the 16 exact names, only inside");

    Clear(w);
    [h input:@"flow7" x:765 y:1049]; Spin(kMoved);
    ok = ScrollSum(w) == -216 && Match(w, @"BC+");
    Spin(kDone - kMoved);
    CHECK(ok && Match(w, @"BC+E") && ScrollSum(w) == -216, "flow: moved within its time, closed a little later");

    Clear(w);
    [h input:@"hflow7" x:765 y:1049]; Spin(kDone);
    ok = [PhasesOn(w, YES) rangeOfString:@"^BC+E$" options:NSRegularExpressionSearch].location == 0 && ScrollSum(w) == 0 && Aimed(w, CGPointMake(522.75, 530.75), CGPointMake(382.75, 524.75));
    int side = 0;
    for (id e in w.events) side += (int)CGEventGetIntegerValueField((__bridge CGEventRef)e, kCGScrollWheelEventPointDeltaAxis2);
    CHECK(ok && side == -216, "hflow: the same scroll, sideways only, same point and target");
    Clear(w);
    ok = YES;
    for (NSString *bad in @[ @"hflow", @"hflow16", @"hflow01", @"Hflow1", @"hFlow1", @"hflow1 ", @"xflow1" ]) ok = ok && ![h input:bad x:765 y:1049];
    ok = ok && ![h input:@"hflow1" x:1440 y:0];
    Spin(0.2);
    CHECK(ok && w.events.count == 0, "hflow: only the 16 exact names, only inside");

    // Trains on the real clock.
    Clear(w);
    ok = YES;
    for (int i = 0; i < 9; i++) { ok = ok && [h input:@"flow2" x:765 y:1049]; if (i) ok = ok && [h.scrollStatus isEqual:@"送信中"]; Spin(0.111); }
    int sum = ScrollSum(w);
    Spin(kDone);
    CHECK(ok && sum <= -8 * 24 && Match(w, @"BC+E") && ScrollSum(w) == -9 * 24, "train: one gesture, exact total, never behind by a packet");
    Clear(w);
    for (int i = 0; i < 9; i++) { if (i != 4) [h input:@"flow10" x:765 y:1049]; Spin(0.09); }
    Spin(kDone);
    CHECK(Match(w, @"BC+E") && ScrollSum(w) == 8 * 24, "train: a lost packet does not split it");
    Clear(w);
    for (int i = 0; i < 4; i++) [h input:@"flow15" x:765 y:1049];
    Spin(kMoved);
    CHECK(ScrollSum(w) == 4 * 216 && Match(w, @"BC+"), "burst: summed, still over within the time of one packet");
    Spin(kDone - kMoved);

    // Reversing.
    Clear(w);
    [h input:@"flow7" x:765 y:1049]; Spin(0.05);
    NSUInteger n = w.events.count;
    sum = ScrollSum(w);
    [h input:@"flow8" x:765 y:1049]; Spin(kDone);
    ok = sum < 0 && sum > -216 && ScrollSum(w) == sum + 6 && Match(w, @"BC+E");
    for (NSUInteger i = n; i < w.events.count; i++) ok = ok && Delta(w, i) >= 0;
    CHECK(ok, "reverse: old rest dropped at once, 12 px the other way, one gesture");

    // Another cell, and a change between flow and the old scroll actions.
    Clear(w);
    [h input:@"flow3" x:765 y:1049]; Spin(0.05);
    sum = ScrollSum(w);
    [h input:@"flow3" x:765 y:1172]; Spin(kDone);
    CHECK(sum < 0 && sum > -40 && Match(w, @"BC*EBC*E") && ScrollSum(w) == sum - 40 && Near(CGEventGetLocation(Event(w, 0)), CGPointMake(522.75, 530.75)) &&
          Near(w.locals.lastObject.pointValue, CGPointMake(382.75, 586.25)), "another cell: ended where it began, old rest dropped");
    // A fast scroll in one pane, then a tiny one the same way in the pane beside it.
    Clear(w);
    [h input:@"flow7" x:765 y:1049]; Spin(0.05);
    n = w.events.count;
    sum = ScrollSum(w);
    [h input:@"flow0" x:1100 y:1049]; Spin(kDone);
    ok = sum < 0 && sum > -216 && Match(w, @"BC*EBC*E") && ScrollSum(w) == sum - 6;
    for (NSUInteger i = 0; i < w.events.count; i++) // event n is the end of the first gesture
        ok = ok && Near(CGEventGetLocation(Event(w, i)), i <= n ? CGPointMake(522.75, 530.75) : CGPointMake(690.25, 530.75));
    CHECK(ok, "another pane, same direction: only its own 12 px arrive there");
    Clear(w);
    [h input:@"fastUp" x:765 y:1049]; Spin(0.06); [h input:@"flow8" x:765 y:1049];
    sum = ScrollSum(w);
    Spin(kDone);
    CHECK(sum > 0 && sum < 590 && Match(w, @"BC*EBC*E") && ScrollSum(w) == sum + 6, "flow after an old scroll: old rest dropped");
    Clear(w);
    [h input:@"flow15" x:765 y:1049]; Spin(0.05); [h input:@"up" x:765 y:1049];
    sum = ScrollSum(w);
    Spin(0.4);
    CHECK(sum > 0 && sum < 216 && Match(w, @"BC*EBC*E") && ScrollSum(w) == sum + 160, "old scroll after flow: as before");

    // Other actions, and refusals.
    Clear(w);
    [h input:@"flow7" x:765 y:1049]; Spin(0.05); [h input:@"tap" x:765 y:1049];
    ok = [h.scrollStatus isEqual:@"中断（一部送信済み）：別の操作がありました"] && ![h input:@"flow7" x:765 y:1049] && [h.scrollStatus isEqual:@"拒否：ボタンを操作中です"];
    Spin(0.2);
    n = w.events.count;
    ok = ok && n > 3 && CGEventGetType(Event(w, n - 1)) == kCGEventLeftMouseUp && CGEventGetType(Event(w, n - 2)) == kCGEventLeftMouseDown;
    [w.events removeObjectsInRange:NSMakeRange(n - 2, 2)];
    CHECK(ok && Match(w, @"BC*E") && ScrollSum(w) > -216, "tap during flow: ended first, rest dropped, flow refused while held");
    Clear(w);
    [h input:@"flow7" x:765 y:1049]; Spin(0.05); [h input:@"flow99" x:765 y:1049]; Spin(kDone);
    CHECK(Match(w, @"BC*E") && ScrollSum(w) > -216, "unknown name during flow: stops it");

    [[h valueForKey:@"_health"] invalidate]; // as in TestScroll: the tick alone must notice
    int raises = w.raises;
    for (int i = 0; i < 7; i++) {
        CGRect was = w.now;
        Clear(w);
        ok = [h input:@"flow7" x:765 y:1049];
        if (i != 5) Spin(i == 6 ? kMoved : 0.05); // 5: before the first tick, 6: all sent, still open
        n = w.events.count;
        if (i == 0 || i > 4) w.focusValue = 0;
        if (i == 1) w.focusValue = -1;
        if (i == 2) w.covered = YES;
        if (i == 3) w.now = CGRectOffset(was, 30, 0);
        if (i == 4) w.block = @"lock";
        Spin(0.04);
        w.focusValue = 1; w.covered = NO; w.now = was; w.block = nil;
        Spin(kDone);
        ok = ok && w.events.count == n && (i == 5 ? n == 0 : Match(w, @"BC*")) && [h.scrollStatus hasPrefix:@"中断"];
        Clear(w);
        ok = ok && [h input:@"flow8" x:765 y:1049]; Spin(kDone);
        CHECK(ok && Match(w, @"BC*E") && ScrollSum(w) == 6, ((const char *[]){"flow, focus lost: silent, no resume, next one is new", "flow, system dialog",
              "flow, covered", "flow, moved", "flow, locked", "flow, focus lost before the first tick", "flow, focus lost while waiting for the next packet"})[i]);
    }
    CHECK(w.raises == raises, "flow: interruption never raises the target");
    Clear(w);
    w.focusValue = -1; ok = ![h input:@"flow1" x:765 y:1049] && [h.scrollStatus isEqual:@"拒否：対象ウィンドウが前面にありません"];
    w.focusValue = 1; w.covered = YES; ok = ok && ![h input:@"flow1" x:765 y:1049] && [h.scrollStatus isEqual:@"拒否：別の表示が重なっています"];
    w.covered = NO; w.block = @"lock"; ok = ok && ![h input:@"flow1" x:765 y:1049] && [h.scrollStatus isEqual:@"拒否：ウィンドウの状態を確認できません"];
    w.block = nil; Spin(0.2);
    CHECK(ok && w.events.count == 0, "flow refused: dialog, covered, locked");
    [h input:@"flow7" x:765 y:1049]; Spin(0.05); [h stop];
    n = w.events.count;
    ok = Match(w, @"BC*E") && ![h input:@"flow7" x:765 y:1049] && [h.scrollStatus isEqual:@"拒否：接続中ではありません"];
    Spin(0.2);
    CHECK(ok && w.events.count == n, "stop during flow: ended once, then refused");

    // 900x988 points are shown as 1440x1581 pixels: 12 pixels are 7.4991 points.
    w = [FakeWorld new]; w.minWidth = 900;
    h = Start(w, 1.0);
    for (int i = 0; i < 9; i++) { [h input:@"flow0" x:765 y:1049]; Spin(0.111); }
    Spin(kDone);
    CHECK(Match(w, @"BC+E") && ScrollSum(w) == (int)lround(-9 * 12 * 988.0 / 1581) && ScrollSum(w) != -9 * 7, "train of 12 px: parts of a point are carried");
    [h stop];
}

// From a switch to the first scroll. Placement is confirmed after three looks 80 ms apart, so not before 0.24 s.
static void TestSwitch(void) {
    void (^fixes)(FakeWorld *) = ^(FakeWorld *w) { if (w.raises == 2) w.focusValue = 1; };
    FakeWorld *w = [FakeWorld new];
    w.focusValue = 0; w.active =YES; w.onRaise = fixes;
    MKHub *h = Start(w, 1.0);
    BOOL ok = gFrames >= 1 && !gErrors && w.captures == 1 && w.raises == 2 && [h input:@"flow7" x:765 y:1049];
    Spin(kDone);
    CHECK(ok && Match(w, @"BC+E") && ScrollSum(w) == -216 && w.raises == 2, "switch, another window of the app focused: one more raise, first scroll arrives whole");
    [h stop];

    w = [FakeWorld new];
    w.focusValue = 0; w.active =YES;
    h = Start(w, 1.5);
    CHECK(gFrames >= 1 && !gErrors && w.captures == 1 && w.raises == 2, "switch, focus never comes: raised once more only, still shown");
    ok = ![h input:@"flow7" x:765 y:1049];
    w.focusValue = 1;
    Spin(kDone);
    CHECK(ok && !w.events.count, "switch, focus never comes: first scroll refused, not replayed later");
    [h stop];

    w = [FakeWorld new];
    w.focusValue = 0; w.active =YES; w.minWidth = 900; // placed twice
    h = Start(w, 1.5);
    CHECK(gFrames >= 1 && !gErrors && w.raises == 2, "switch, window centered again: still one more raise only");
    [h stop];

    w = [FakeWorld new];
    w.focusValue = 0;
    h = Start(w, 1.5);
    CHECK(gFrames >= 1 && !gErrors && w.raises == 1, "switch, another app in front: left alone, still shown");
    [h stop];

    w = [FakeWorld new];
    w.focusValue = -1; w.active =YES;
    h = Start(w, 1.0);
    CHECK(gFrames >= 1 && !gErrors && w.raises == 1, "switch, system dialog: left alone, still shown");
    [h stop];

    w = [FakeWorld new];
    w.focusValue = 0;
    h = Start(w, 0.4);
    ok = !gFrames && !w.captures;
    w.focusValue = 1;
    Spin(0.4);
    CHECK(ok && gFrames >= 1 && w.captures == 1 && w.raises == 1 && [h input:@"flow7" x:765 y:1049], "switch, app slow to come to the front: picture waits, no raise, first scroll accepted");

    // Live now, the app still in front but its focus elsewhere.
    Spin(0.05);
    w.focusValue = 0; w.active =YES;
    Spin(kDone);
    CHECK(Match(w, @"BC*") && w.raises == 1, "live, another window of the app takes the focus: scroll stops, no raise");
    [h stop];

    // Placement confirmed only just in time, on a hand-set clock: the wait for focus is no placement failure.
    w = [FakeWorld new];
    w.focusValue = 0;
    double t = gClock = MKNow();
    h = Start(w, 0);
    for (NSNumber *at in @[ @2.30, @2.38, @2.46, @2.54, @2.80 ]) { gClock = t + at.doubleValue; [h settle]; }
    ok = !gErrors && !w.captures;
    gClock = t + 2.90; [h settle];
    CHECK(ok && !gErrors && w.captures == 1 && w.raises == 1, "switch, placed late and no focus: waits its own 0.4 s, then shown");
    [h stop];
    gClock = 0;
}

// Runs what was sent to the main queue. With the clock set by hand, a timer that gets in as well finds nothing to move.
static void Drain(void) { Spin(0.003); }

// Exact 60 Hz ticks from the given one until the gesture is closed.
static void Ticks(MKHub *h, FakeWorld *w, double start, int from) {
    for (int k = from; k <= 30 && ![Phases(w) hasSuffix:@"E"]; k++) { gClock = start + k / 60.0; [h scrollTick]; }
}

// The tick ahead of the timer that starts a flow from rest.
static void TestFirst(void) {
    FakeWorld *w = [FakeWorld new];
    MKHub *h = Start(w, 1.0);
    const int frame = (int)lround(216 * MKGlide(kMKFrame / kMKFlowTime)), lead = (int)lround(216 * MKGlide(kMKLead / kMKFlowTime));
    double t = gClock = MKNow();
    BOOL ok = [h input:@"flow15" x:765 y:1049] && !w.events.count && [h.scrollStatus isEqual:@"送信待ち"];
    Drain();
    CHECK(ok && Match(w, @"B") && ScrollSum(w) == lead && lead > 0 && lead < frame, "first flow: moves before the first frame is over, by less than a frame's worth");
    Ticks(h, w, t, 1);
    ok = YES;
    for (NSUInteger i = 1; i < w.events.count; i++) ok = ok && Delta(w, i) <= frame + 1 && (i > 8 || Delta(w, i) >= frame - 1); // 8 ticks at even speed
    CHECK(ok && Match(w, @"BC{8,}E") && ScrollSum(w) == 216, "first flow: then even, no jump, exact total, one gesture");

    Clear(w);
    t = gClock = MKNow();
    ok = YES;
    for (int i = 0; i < 3; i++) ok = ok && [h input:@"flow15" x:765 y:1049];
    Drain();
    ok = ok && Match(w, @"B") && ScrollSum(w) == (int)lround(648 * MKGlide(kMKLead / kMKFlowTime));
    Ticks(h, w, t, 1);
    CHECK(ok && Match(w, @"BC+E") && ScrollSum(w) == 648, "first flow, three packets at once: one early tick, exact total");

    Clear(w);
    t = gClock = MKNow();
    ok = [h input:@"up" x:765 y:1049];
    gClock = t + kMKFrame; [h scrollTick];
    ok = ok && ScrollSum(w) == (int)lround(160 * MKEase(kMKFrame / 0.18));
    Ticks(h, w, t, 2);
    CHECK(ok && Match(w, @"BC+E") && ScrollSum(w) == 160, "old scrolls: start as before");

    // Trouble between the packet and its early tick: silence, also after the trouble is gone.
    [[h valueForKey:@"_health"] invalidate]; // as in TestScroll: the tick alone must notice
    int raises = w.raises;
    for (int i = 0; i < 6; i++) {
        CGRect was = w.now;
        Clear(w);
        gClock = MKNow();
        ok = [h input:@"flow15" x:765 y:1049];
        if (i < 2) w.focusValue = 0;
        if (i == 1) w.active =YES;
        if (i == 2) w.focusValue = -1;
        if (i == 3) w.covered = YES;
        if (i == 4) w.now = CGRectOffset(was, 30, 0);
        if (i == 5) w.block = @"lock";
        Drain();
        ok = ok && [h.scrollStatus hasPrefix:@"中断（未送信）"];
        w.focusValue = 1; w.active =w.covered = NO; w.now = was; w.block = nil;
        gClock = 0;
        Spin(0.1);
        CHECK(ok && !w.events.count && w.raises == raises, ((const char *[]){"early tick, another app in front: nothing posted, no raise, no replay",
              "early tick, another window focused", "early tick, system dialog", "early tick, covered", "early tick, moved", "early tick, locked"})[i]);
    }

    // The gesture is gone before its early tick.
    Clear(w);
    [h input:@"flow15" x:765 y:1049]; [h input:@"flow8" x:1100 y:1049];
    Spin(kDone);
    CHECK(Match(w, @"BC*E") && ScrollSum(w) == 6 && Near(CGEventGetLocation(Event(w, 0)), CGPointMake(690.25, 530.75)), "early tick, another pane first: only the new gesture moves");
    Clear(w);
    [h input:@"flow15" x:765 y:1049]; [h input:@"tap" x:765 y:1049];
    Spin(0.2);
    CHECK(w.events.count == 2 && CGEventGetType(Event(w, 0)) == kCGEventLeftMouseDown && CGEventGetType(Event(w, 1)) == kCGEventLeftMouseUp, "early tick, tap first: only the tap");
    Clear(w);
    [h input:@"flow15" x:765 y:1049]; [h stop];
    Spin(0.1);
    CHECK(!w.events.count, "early tick, stopped first: nothing posted");
}

int main(void) {
    @autoreleasepool {
        TestNoSetter();
        CGPoint p = CGPointZero;
        CHECK(CGRectEqualToRect(MKFit(CGRectMake(0, 0, 1440, 1976), 1), CGRectMake(0, 0, 1440, 1976)), "fit: 1x full");
        CHECK(CGSizeEqualToSize(MKFit(CGRectMake(0, 25, 1800, 1100), 2).size, CGSizeMake(720, 988)), "fit: 2x native cap");
        CGRect small = MKFit(CGRectMake(0, 25, 1512, 900), 2);
        CHECK(small.size.height == 900 && fabs(small.size.width / small.size.height - 720.0 / 988) < 0.002, "fit: small keeps aspect");
        CGRect win = CGRectMake(100, 50, 720, 988);
        CHECK(MKMap(0, 0, win, &p) && p.x == 100.25 && p.y == 50.25, "map: first pixel");
        CHECK(MKMap(1439, 1975, win, &p) && p.x == 819.75 && p.y == 1037.75, "map: last pixel");
        CHECK(!MKMap(1440, 0, win, &p) && !MKMap(0, -1, win, &p), "map: range");
        CGRect wide = CGRectMake(0, 0, 900, 988);
        CGRect box = MKPlace(wide.size);
        CHECK(box.size.width == 1440 && box.size.height == 1581 && box.origin.y == 197, "place: centered letterbox");
        CHECK(!MKMap(700, 10, wide, &p) && MKMap(720, 988, wide, &p) && fabs(p.y - 494) < 1, "map: letterbox rejected, center exact");
        CHECK(MKEase(0) == 0 && MKEase(1) == 1 && MKEase(0.5) > 0.5, "ease");

        CGImageRef src = Solid(1800, 1976), out = MKCompose(src, wide.size);
        CHECK(out && Red(out, 720, 100) == 0 && Red(out, 720, 988) == 255 && Red(out, 720, 1900) == 0, "compose: black bars");
        CGImageRelease(out);
        out = MKCompose(src, win.size);
        CHECK(!out, "compose: mismatched image dropped");
        CGImageRelease(out);
        CGImageRelease(src);

        FakeWorld *w = [FakeWorld new];
        MKHub *h = Start(w, 1.0);
        CHECK(gFrames >= 1 && gErrors == 0 && w.raises == 1, "begin: first frame");
        CHECK(CGSizeEqualToSize(w.now.size, CGSizeMake(720, 988)) && [gQuality hasPrefix:@"原寸"], "begin: placed, native quality");
        int before = gFrames;
        Spin(1.0);
        CHECK(gFrames > before, "static window keeps delivering");
        CHECK([h input:@"tap" x:720 y:988], "tap accepted");
        CHECK(![h input:@"tap" x:720 y:988], "tap while held rejected");
        Spin(0.15);
        CHECK(w.events.count == 2 && CGEventGetType(Event(w, 0)) == kCGEventLeftMouseDown && CGEventGetType(Event(w, 1)) == kCGEventLeftMouseUp, "tap: down then up");
        CGPoint at = CGEventGetLocation(Event(w, 0));
        CHECK(fabs(at.x - 500.25) < 0.01 && fabs(at.y - 500.25) < 0.01, "tap: point");
        CHECK(CGEventGetIntegerValueField(Event(w, 0), kCGMouseEventWindowUnderMousePointer) == 77 &&
              !(CGEventGetFlags(Event(w, 0)) & (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift)), "tap: window field, no modifiers");
        CHECK(![h input:@"erase" x:1 y:1] && ![h input:@"tap" x:-1 y:1], "bad input rejected");

        [w.events removeAllObjects];
        [h input:@"up" x:720 y:988]; Spin(0.4);
        CHECK(ScrollSum(w) == 160 && w.events.count > 3, "scroll up: 160 animated");
        [w.events removeAllObjects];
        [h input:@"fastDown" x:720 y:988]; Spin(0.5);
        CHECK(ScrollSum(w) == -590, "scroll fastDown: -590");
        [w.events removeAllObjects];
        [h input:@"fastUp" x:720 y:988]; Spin(0.05);
        w.focusValue = 0;
        NSUInteger n = w.events.count;
        Spin(0.3);
        CHECK(w.events.count == n && ScrollSum(w) < 590, "scroll stops when unsafe");
        CHECK(![h input:@"tap" x:720 y:988] && w.raises == 2 && w.events.count == n, "focus lost: refocus, action dropped");
        w.focusValue = -1;
        CHECK(![h input:@"tap" x:720 y:988] && w.raises == 2, "system dialog: untouched");
        w.focusValue = 1; w.covered = YES;
        CHECK(![h input:@"tap" x:720 y:988], "covered point rejected");
        w.covered = NO;

        [w.events removeAllObjects];
        [h input:@"right" x:720 y:988];
        [h stop];
        CHECK(w.events.count == 2 && CGEventGetType(Event(w, 1)) == kCGEventRightMouseUp, "stop releases button");
        CHECK(CGRectEqualToRect(w.now, kOriginal) && w.ends == 1, "stop restores window synchronously");
        before = gFrames;
        CGImageRef late = Solid(1440, 1976);
        w.image(late);
        CGImageRelease(late);
        Spin(0.5);
        CHECK(gFrames == before && gErrors == 0 && ![h input:@"tap" x:720 y:988], "stop suppresses callbacks and input");

        w = [FakeWorld new];
        h = Start(w, 0.02);
        [h stop];
        Spin(0.6);
        CHECK(w.captures == 0 && gFrames == 0 && gErrors == 0 && CGRectEqualToRect(w.now, kOriginal), "cancel while placing");

        w = [FakeWorld new]; w.captureFails = YES;
        h = Start(w, 1.0);
        CHECK(gErrors == 1 && CGRectEqualToRect(w.now, kOriginal), "capture failure: one error, restored");

        w = [FakeWorld new]; w.minWidth = 900;
        h = Start(w, 1.0);
        CHECK(gFrames >= 1 && w.now.size.width == 900 && w.now.origin.x == 50, "constrained window centered");
        CHECK(![h input:@"tap" x:720 y:5], "letterbox tap rejected");
        w.now = CGRectOffset(w.now, 30, 0);
        CHECK(![h input:@"tap" x:720 y:988] && w.events.count == 0, "moved window: input rejected at once");
        Spin(0.6);
        CHECK(gErrors == 1 && CGRectEqualToRect(w.now, kOriginal), "moved window: error, restored");

        w = [FakeWorld new];
        h = Start(w, 1.0);
        w.gone = YES; Spin(0.6);
        CHECK(gErrors == 1, "closed window: error");

        w = [FakeWorld new];
        h = Start(w, 1.0);
        w.block = @"lock";
        CHECK(![h input:@"tap" x:720 y:988], "locked: input rejected");
        Spin(0.6);
        CHECK(gErrors == 1, "locked: error");

        w = [FakeWorld new]; w.block = @"no permission";
        h = Start(w, 0.1);
        CHECK(gErrors == 1 && CGRectEqualToRect(w.now, kOriginal) && w.raises == 0, "no permission: nothing touched");

        CHECK(MKGetWindow() != NULL, "_AXUIElementGetWindow symbol present (lookup only)");
        TestIdentity();
        w = [FakeWorld new]; w.strict = YES; w.process =Run(Fake(@"org.example.other", @"Rex"));
        h = Start(w, 0.6);
        CHECK(gErrors == 1 && gFrames == 0 && w.raises == 0 && w.captures == 0 && CGRectEqualToRect(w.now, kOriginal), "identity changed: begin fails, nothing touched");
        TestButtons();
        TestScroll();
        TestFlow();
        TestSwitch();
        TestFirst();
        TestLatest();
        printf("%d checks, %d failed\n", gCount, gFail);
    }
    return gFail ? 1 : 0;
}
