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
static void *StubSym(void *handle, const char *name) {
    return strcmp(name, "CGEventSetWindowLocation") ? dlsym(handle, name) : (void *)StubSetPoint;
}
#define dlsym StubSym
#import "Hub.m"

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
- (void)raise { _raises++; }
- (BOOL)frontmost { return _focusValue == 1; }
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
static NSString *Phases(FakeWorld *w) {
    NSMutableString *out = [NSMutableString string];
    for (id o in w.events) {
        CGEventRef e = (__bridge CGEventRef)o;
        int64_t d = CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis1);
        NSEvent *n = CGEventGetType(e) == kCGEventScrollWheel ? [NSEvent eventWithCGEvent:e] : nil;
        BOOL ok = n && n.hasPreciseScrollingDeltas && n.momentumPhase == NSEventPhaseNone && n.scrollingDeltaY == d && n.scrollingDeltaX == 0 &&
                  fabs(CGEventGetDoubleValueField(e, kCGScrollWheelEventFixedPtDeltaAxis1) - d / 10.0) < 0.001;
        NSString *s = !ok ? @"?" : n.phase == NSEventPhaseBegan && d ? @"B" : n.phase == NSEventPhaseChanged && d ? @"C" : n.phase == NSEventPhaseEnded && !d ? @"E" : @"?";
        [out appendString:s];
    }
    return out;
}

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
    CHECK(ok && w.events.count == 2 && isnan(w.locals[0].pointValue.x) && CGEventGetIntegerValueField(Event(w, 0), kCGEventTargetUnixProcessID) != kPID,
          "tap: unchanged by the scroll fields, scroll refused while held");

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
    [h input:@"up" x:720 y:988]; Spin(0.06); [h input:@"up" x:720 y:1200]; Spin(0.4);
    CHECK(Match(w, @"BC*EBC+E") && ScrollSum(w) == 320 && Near(CGEventGetLocation(Event(w, 0)), CGPointMake(500.25, 500.25)) &&
          Near(w.locals.lastObject.pointValue, CGPointMake(360.25, 600.25)), "another place: first gesture ended where it began, then a new one");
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

int main(void) {
    @autoreleasepool {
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
        TestScroll();
        TestLatest();
        printf("%d checks, %d failed\n", gCount, gFail);
    }
    return gFail ? 1 : 0;
}
