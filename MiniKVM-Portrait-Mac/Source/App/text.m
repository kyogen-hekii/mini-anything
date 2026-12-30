// Text pass-through and choice identity. Hub, Link, display engine and screens are all fakes; no window is ever shown.
#define MK_TESTING 1
#include "main.m"
#import "../Compose/Text.h"

static int gBad, gRun;
#define CHECK(c, name) do { gRun++; if (!(c)) { gBad++; printf("NG  %s (line %d)\n", name, __LINE__); } } while (0)

// ---- Fakes ----
static NSArray<NSDictionary *> *gChoices;
static NSMutableArray<MKHub *> *gHubs;   // hubs that began, in order
static MKLink *gLink;
static BOOL gAccept = YES;
@implementation MKHub { @public NSDictionary *_got; NSMutableArray *_in; BOOL _stopped; void (^_frame)(CGImageRef, NSString *); }
- (NSArray<NSDictionary *> *)choices { return gChoices; }
- (void)begin:(NSDictionary *)c screen:(NSScreen *)s frame:(void (^)(CGImageRef, NSString *))f error:(void (^)(NSString *))e {
    _got = c; _frame = f; _in = [NSMutableArray new]; [gHubs addObject:self];
}
- (BOOL)input:(NSString *)a x:(int)x y:(int)y { [_in addObject:@[a, @(x), @(y)]]; return gAccept; }
- (void)stop { _stopped = YES; }
@end
@implementation MKLink { @public void (^_h)(NSString *, int, int); int _role; }
- (BOOL)start:(void (^)(NSString *, int, int))h { _h = h; gLink = self; return YES; }
- (void)setRole:(int)r { _role = r; }
- (void)stop { _role = 0; } // keeps the handler on purpose, to imitate a late callback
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
- (NSRect)frame { return NSMakeRect(0, 0, VOW, VOH); }
- (CGFloat)backingScaleFactor { return 1; }
- (NSString *)localizedName { return @"Fake"; }
@end
static NSArray<NSScreen *> *Screens(void) { static id s; if (!s) s = [FakeScreen new]; return @[s]; }
static MKFacts Facts(NSScreen *s) { return (MKFacts){VOW, VOH, 0, NO}; }
static NSString *Nothing(void) { return nil; }
static NSArray<NSNumber *> *NoLab(void) { return @[]; }
static BOOL Yes(void) { return YES; }
static void NoAsk(void) { abort(); }
static int NoInput(void) { return 0; } // never looks at the real Haas process

// ---- Helpers ----
static void Spin(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static void Frame(MKHub *h) {
    CGContextRef c = CGBitmapContextCreate(NULL, VPW, VPH, 8, 0, VPSRGB(), kBGRA);
    CGImageRef i = CGBitmapContextCreateImage(c); h->_frame(i, @"原寸"); CGImageRelease(i); CGContextRelease(c);
}
static BOOL Arm(MKSession *s) {
    for (int i = 0; i < 100 && !s.armed; i++) { [s heartbeat]; Spin(0.03); }
    return s.armed && gLink->_role == s.role;
}
static NSString *T(NSString *body) { return [@"text:" stringByAppendingString:body]; }
static NSString *Times(NSString *s, int n) { return [@"" stringByPaddingToLength:s.length * n withString:s startingAtIndex:0]; }
static void Send(NSString *a, int x, int y) { gLink->_h(a, x, y); }
static NSDictionary *Choice(int role, NSString *bundle) {
    return @{@"role": @(role), @"title": [NSString stringWithFormat:@"W%d", role], @"pid": @(100 + role), @"wid": @(200 + role), @"bundle": bundle, @"bundleID": bundle, @"extra": @[@1, @"x"]};
}
// The real Compose assembler, fed the way Link feeds it
static NSString *Assemble(NSString *body, int role) {
    NSData *d = [body dataUsingEncoding:NSUTF32LittleEndianStringEncoding]; const uint32_t *u = d.bytes; int n = (int)(d.length / 4);
    uint32_t h = 0; for (int i = 0; i < n; i++) h = (h * 31 + u[i]) & 65535;
    int head = (int)((uint32_t)n << 16 | h); MKText *t = [MKText new]; double now = 1;
    if ([t take:10 x:head >> 12 y:head & 4095 role:role time:now]) return nil;
    for (int i = 0; i < n; i++) if ([t take:11 x:(int)(u[i] >> 12) y:(int)(u[i] & 4095) role:role time:now += 0.1]) return nil;
    return [t take:12 x:head >> 12 y:head & 4095 role:role time:now];
}

int main(void) {
    @autoreleasepool {
        gHeadless = YES; gEnv = gSupport = Nothing; gLab = NoLab; gScreens = Screens; gFacts = Facts; gSC = gAX = Yes; gAskSC = gAskAX = NoAsk; gInput = NoInput;
        gHubs = [NSMutableArray new]; gChoices = @[Choice(1, @"a.rex"), Choice(2, @"a.web"), Choice(3, @"a.claude")];

        // Validation
        NSString *emoji96 = Times(@"😀", 96);
        for (NSString *s in @[@"A", @" ", @"こんにちは。", @"𠮷野家😀é", @"stop", @"rex", @"text:", @"゙か", @"👩‍👩‍👧", Times(@"あ", 96), emoji96]) CHECK(MKTextOK(T(s), 0, 0), "valid text");
        for (int c = 0; c < 0xA0; c++) if (c < 0x20 || c >= 0x7F) { unichar u = (unichar)c; CHECK(!MKTextOK(T([@"a" stringByAppendingString:[NSString stringWithCharacters:&u length:1]]), 0, 0), "control refused"); }
        const unichar hi[] = {0xD83D}, lo[] = {0xDE00}, swapped[] = {0xDE00, 0xD83D}, hiA[] = {0xD83D, 'A'}, ls[] = {0x2028}, ps[] = {0x2029};
        for (NSString *s in @[@"", Times(@"a", 97), Times(@"😀", 97), [emoji96 stringByAppendingString:@"a"], [NSString stringWithCharacters:hi length:1], [NSString stringWithCharacters:lo length:1],
             [NSString stringWithCharacters:swapped length:2], [NSString stringWithCharacters:hiA length:2], [NSString stringWithCharacters:ls length:1], [NSString stringWithCharacters:ps length:1]]) CHECK(!MKTextOK(T(s), 0, 0), "invalid text refused");
        CHECK(!MKTextOK(T(@"a"), 1, 0) && !MKTextOK(T(@"a"), 0, 1) && !MKTextOK(T(@"a"), -1, 0), "x and y must be 0");
        CHECK(!MKTextOK(@"Text:a", 0, 0) && !MKTextOK(@"text", 0, 0) && !MKTextOK(@"tap", 0, 0) && !MKTextOK(nil, 0, 0), "other actions are not text");

        // Choices reach the Hub untouched, through the panel
        MKController *c = [MKController new]; MKSession *s = c.session; s.openView = ^BOOL(MKRequest *r) { return YES; };
        for (int i = 0; i < 3; i++) CHECK(c.windows[i].selectedItem.representedObject == gChoices[i], "a sole candidate is selected by default");
        CHECK(s.state == MKIdle && gHubs.count == 0, "selecting by default never starts anything");
        [c reloadChoices:nil]; [c go:nil];
        CHECK(gHubs.count == 1 && gHubs[0]->_got == gChoices[0], "Hub gets the very same dictionary, extra fields included");

        // Nothing passes before the strip and heartbeat were shown
        MKHub *rex = gHubs[0]; MKLink *link = gLink;
        Send(T(@"早い"), 0, 0); Frame(rex); Spin(0.01); Send(T(@"早い"), 0, 0);
        CHECK(s.state == MKLive && !s.armed && rex->_in.count == 0, "text before arming is dropped");
        CHECK(Arm(s), "armed for Rex");

        // Pass-through
        for (NSString *b in @[@"秘密の文章", @"stop", @"rex", @"flow3", @"゙か", emoji96]) {
            NSString *a = T(Assemble(b, 1)); [rex->_in removeAllObjects]; Send(a, 0, 0); Spin(0.01);
            CHECK(rex->_in.count == 1 && [rex->_in[0] isEqual:(@[T(b), @0, @0])], "text delivered once, unchanged");
            CHECK(s.state == MKLive && s.role == 1 && gHubs.count == 1, "text never acts as a command");
        }
        [rex->_in removeAllObjects];
        Send(T(@"秘密"), 1, 0); Send(T(@"秘密"), 0, 7); Send(T(@"秘密\n"), 0, 0); Send(T(@""), 0, 0); Send(T(Times(@"密", 97)), 0, 0); Send(@"enter", 0, 0);
        CHECK(rex->_in.count == 0, "bad text never reaches the Hub");
        gAccept = NO; Send(T(@"秘密"), 0, 0);
        CHECK(rex->_in.count == 1 && [s.message containsString:@"文字を入力できませんでした"] && ![s.message containsString:@"秘密"], "refusal is reported without the text");
        gAccept = YES; Send(T(@"秘密"), 0, 0);
        CHECK(![s.message containsString:@"秘密"] && [s.message containsString:@"出力しています"], "message recovers without the text");
        [rex->_in removeAllObjects]; Send(@"tap", 1439, 1975); Send(@"tap", 1440, 0); Send(@"up", 0, -1);
        CHECK(rex->_in.count == 1, "ordinary actions keep their bounds");
        [rex->_in removeAllObjects]; Send(@"flow15", 1395, 1914); Send(@"flow16", 45, 61); Send(@"flow07", 45, 61); Send(@"flow", 45, 61);
        CHECK([rex->_in isEqual:(@[@[@"flow15", @1395, @1914]])], "only exact short scroll names pass, on a Link without flowAvailable too");
        [rex->_in removeAllObjects]; Send(@"padKey", 5, 1446); Send(T(@"padKey"), 0, 0); Send(T(@"padKey"), 5, 1446); Send(@"padKey", 5, 0); Send(@"padKey", 0, 1446);
        CHECK([rex->_in isEqual:(@[@[@"padKey", @5, @1446], @[T(@"padKey"), @0, @0]])], "a pad key is not text, and text is not a pad key");
        [rex->_in removeAllObjects]; Send(@"padBurst", 0x555, 1446); Send(T(@"padBurst"), 0, 0); Send(T(@"padBurst"), 0x555, 1446); Send(@"padBurst", 0x505, 1446); Send(@"padBurst", 0, 0); Send(@"padBurst", 5, 1446);
        CHECK([rex->_in isEqual:(@[@[@"padBurst", @1365, @1446], @[T(@"padBurst"), @0, @0]])], "a burst arrives as one action, is not text, and text is not a burst");
        [rex->_in removeAllObjects]; Send(T(@"秘密"), 0, 0); Send(@"padBurst", 0x550, 1446); Send(@"padKey", 5, 1446); Send(T(@"秘密"), 0, 0);
        CHECK([rex->_in isEqual:(@[@[T(@"秘密"), @0, @0], @[@"padBurst", @1360, @1446], @[@"padKey", @5, @1446], @[T(@"秘密"), @0, @0]])], "text, bursts and single keys keep their order");

        // Role change: the old Hub gets nothing more, the new one only after arming
        [rex->_in removeAllObjects]; Send(@"web", 0, 0); Spin(0.02);
        CHECK(gHubs.count == 2 && rex->_stopped && gHubs[1]->_got == gChoices[1] && link->_role == 0, "switched to Chrome, link muted");
        MKHub *web = gHubs[1]; Send(T(@"秘密"), 0, 0); Send(@"padBurst", 0x555, 1446); Frame(rex); Spin(0.02);
        CHECK(s.state == MKPreparing && rex->_in.count == 0 && web->_in.count == 0, "text and bursts during a switch are dropped, late old frame ignored");
        Frame(web); Spin(0.01); Send(@"padBurst", 0x555, 1446); CHECK(!s.armed && web->_in.count == 0, "a burst before arming is dropped"); CHECK(Arm(s) && web->_in.count == 0, "armed for Chrome, nothing was kept back");
        Send(@"padBurst", 0x112, 1446); CHECK(rex->_in.count == 0 && [web->_in isEqual:(@[@[@"padBurst", @274, @1446]])], "a burst goes to the current role only"); [web->_in removeAllObjects];
        Send(T(@"秘密"), 0, 0); CHECK(rex->_in.count == 0 && web->_in.count == 1, "text goes to the current role only");

        // Control off, on again, stop: late callbacks do nothing
        [s setControl:NO]; link->_h(T(@"秘密"), 0, 0); CHECK(web->_in.count == 1, "control off drops text");
        [s setControl:YES]; link->_h(T(@"秘密"), 0, 0); Send(T(@"秘密"), 0, 0); CHECK(gLink != link && web->_in.count == 1 && !s.armed, "new link must arm again");
        CHECK(Arm(s), "armed again"); Send(T(@"秘密"), 0, 0); link->_h(T(@"秘密"), 0, 0); CHECK(web->_in.count == 2, "only the current link counts");
        Send(@"stop", 0, 0); Spin(0.02); Send(T(@"秘密"), 0, 0); Send(@"padBurst", 0x555, 1446);
        CHECK(s.state == MKIdle && web->_stopped && web->_in.count == 2, "text and bursts after stop are dropped");

        // Same PID and window, different app: the choice is lost, never adopted
        NSDictionary *old = gChoices[0]; gChoices = @[Choice(1, @"b.other"), gChoices[1], gChoices[2]];
        MKRequest *r = [c makeRequest:YES]; CHECK(r.choices[@1] == old && r.choices[@2] == gChoices[1], "request holds the stored choice");
        r.role = 1; [s start:r]; CHECK(s.state == MKIdle && gHubs.count == 2, "changed identity refuses to start");
        [c reloadChoices:nil]; CHECK(!c.windows[0].selectedItem.representedObject && c.windows[1].selectedItem.representedObject == gChoices[1], "changed identity needs a new choice");
        [c reloadChoices:nil]; CHECK(!c.windows[0].selectedItem.representedObject && ![c makeRequest:YES].choices[@1], "a lost choice is never replaced by the sole candidate");
        CHECK(MKSame(@{@"role": @1, @"pid": @2, @"wid": @3}, @{@"role": @1, @"pid": @2, @"wid": @3, @"title": @"x"}) && !MKSame(nil, nil), "choices without an identifier still match");

        CHECK(!c.panel.visible && !c.output, "no window was shown");
        printf("%d checks, %d failed\n", gRun, gBad);
    }
    return gBad ? 1 : 0;
}
