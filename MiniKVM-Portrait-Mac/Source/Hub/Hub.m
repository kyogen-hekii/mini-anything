#import "Hub.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <dlfcn.h>

// ---- Allowed applications -------------------------------------------------
// Same rule as WorkspaceKind.classify in WorkspaceCore.swift: Chrome and Claude match by exact identifier.
// Rex has no published identifier, so it matches by exact name. The identifier seen when listing is
// pinned in the choice and must be unchanged when attaching.
static NSString *const kMKClaudeID = @"com.anthropic.claudefordesktop";
static const int32_t kMKFPS = 60;

// 1 Rex, 2 Chrome, 3 Claude, 0 never listed and never attached.
static NSInteger MKRole(NSString *bundle, NSString *name, BOOL regular) {
    if (!regular || !bundle.length) return 0;
    if ([bundle isEqualToString:kMKClaudeID]) return 3;
    if ([@[@"com.google.Chrome", @"com.google.Chrome.beta", @"com.google.Chrome.canary", @"com.google.Chrome.dev"]
            containsObject:bundle]) return 2;
    // Identifiers are case-insensitive to the system. This also drops Chrome web apps that are named Rex.
    NSString *lower = bundle.lowercaseString;
    if ([lower hasPrefix:@"com.google.chrome"] || [lower isEqualToString:kMKClaudeID]) return 0;
    return [name isEqualToString:@"Rex"] ? 1 : 0;
}

static NSInteger MKRoleOf(NSRunningApplication *run) {
    if (!run || run.terminated || run.processIdentifier <= 0) return 0;
    return MKRole(run.bundleIdentifier, run.localizedName, run.activationPolicy == NSApplicationActivationPolicyRegular);
}

static NSArray<NSRunningApplication *> *MKCandidates(NSArray<NSRunningApplication *> *apps, NSInteger role) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSRunningApplication *run in apps) if (role && !run.hidden && MKRoleOf(run) == role) [out addObject:run];
    return out;
}

static NSDictionary *MKChoice(NSInteger role, NSString *title, pid_t pid, CGWindowID wid, NSString *bundle) {
    return @{@"role": @(role), @"title": title, @"pid": @(pid), @"wid": @(wid), @"bundleID": bundle};
}

// The process must still be exactly the one that was listed. The window ID is compared in attach:.
static BOOL MKSame(NSDictionary *choice, NSRunningApplication *run) {
    NSInteger role = MKRoleOf(run);
    id pinned = choice[@"bundleID"];
    return role && role == [choice[@"role"] integerValue] && run.processIdentifier == [choice[@"pid"] intValue] &&
           [pinned isKindOfClass:NSString.class] && [run.bundleIdentifier isEqualToString:pinned];
}

// ---- Pure geometry (global coordinates are top-left origin points) --------
static const int kMKWidth = 1440;
static const int kMKHeight = 1976;

static BOOL MKNear(CGRect a, CGRect b, CGFloat t) {
    return fabs(a.origin.x - b.origin.x) <= t && fabs(a.origin.y - b.origin.y) <= t &&
           fabs(a.size.width - b.size.width) <= t && fabs(a.size.height - b.size.height) <= t;
}

static CGRect MKCenter(CGSize s, CGRect area) {
    return CGRectMake(floor(CGRectGetMidX(area) - s.width / 2), floor(CGRectGetMidY(area) - s.height / 2),
                      s.width, s.height);
}

// Largest 720:988 window whose native pixels do not exceed 1440x1976.
static CGRect MKFit(CGRect area, CGFloat scale) {
    if (!(scale >= 1)) scale = 1;
    CGFloat w = kMKWidth / scale, h = kMKHeight / scale;
    CGFloat s = fmin(1, fmin(area.size.width / w, area.size.height / h));
    return MKCenter(CGSizeMake(floor(w * s), floor(h * s)), area);
}

// Where a window of this size lands inside the 1440x1976 portrait (top-left origin).
static CGRect MKPlace(CGSize win) {
    if (!(win.width > 0) || !(win.height > 0)) return CGRectZero;
    CGFloat s = fmin(kMKWidth / win.width, kMKHeight / win.height);
    CGFloat w = fmin(kMKWidth, round(win.width * s)), h = fmin(kMKHeight, round(win.height * s));
    return CGRectMake(floor((kMKWidth - w) / 2), floor((kMKHeight - h) / 2), w, h);
}

static BOOL MKMap(int x, int y, CGRect win, CGPoint *out) {
    if (x < 0 || y < 0 || x >= kMKWidth || y >= kMKHeight) return NO;
    CGRect p = MKPlace(win.size);
    if (CGRectIsEmpty(p)) return NO;
    CGFloat u = (x + 0.5 - p.origin.x) / p.size.width, v = (y + 0.5 - p.origin.y) / p.size.height;
    if (u < 0 || v < 0 || u >= 1 || v >= 1) return NO; // letterbox
    *out = CGPointMake(win.origin.x + u * win.size.width, win.origin.y + v * win.size.height);
    return YES;
}

static double MKEase(double t) {
    t = fmin(1, fmax(0, t));
    double r = 1 - t;
    return 1 - r * r * r;
}

// Flow packets come about every 80 to 100 ms while a finger moves, at times up to 120. Each plays at an even speed for
// 145 ms, then slows to a stop within 10 ms. In a train the next packet comes before that slowdown shows. Its motion
// starts at the last tick, up to a frame before the packet, so the 145 ms have to cover that frame as well.
static const double kMKFlowTime = 0.155;
static const double kMKFlowEven = 0.145;
static const double kMKFlowWait = 0.1; // the gesture then stays open this long, so a packet up to 255 ms after the last does not split it
static const double kMKFrame = 1.0 / 60;
static const double kMKLead = 0.010; // a flow from rest starts this far back, less than a frame, so it can move at once without a jump
static const double kMKFocusWait = 0.4; // the first picture waits at most this long for focus

static double MKGlide(double t) {
    const double even = kMKFlowEven / kMKFlowTime, speed = 2 / (1 + even);
    t = fmin(1, fmax(0, t));
    return t < even ? speed * t : 1 - speed * (1 - t) * (1 - t) / (2 * (1 - even));
}

// Portrait pixels for exactly "flow0"..."flow15", 0 for anything else. Negative shows later text, as "down" does.
// With side, the same for "hflow0".."hflow15": negative shows what is further right.
static int MKFlow(NSString *action, BOOL side) {
    static const int size[8] = { 12, 24, 48, 80, 128, 192, 288, 432 };
    for (int i = 0; i < 16; i++)
        if ([action isEqualToString:[NSString stringWithFormat:side ? @"hflow%d" : @"flow%d", i]]) return i < 8 ? -size[i] : size[i & 7];
    return 0;
}

static CGImageRef MKCompose(CGImageRef image, CGSize win) CF_RETURNS_RETAINED;
static CGImageRef MKCompose(CGImageRef image, CGSize win) {
    if (!image || !(win.width > 0) || !(win.height > 0)) return NULL;
    CGFloat iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
    if (iw < 1 || ih < 1) return NULL;
    CGFloat ratio = (iw / ih) / (win.width / win.height);
    if (ratio < 0.98 || ratio > 1.02) return NULL; // never show an image that input would not match
    CGRect p = MKPlace(win);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, kMKWidth, kMKHeight, 8, kMKWidth * 4, cs,
                                           (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!c) return NULL;
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextFillRect(c, CGRectMake(0, 0, kMKWidth, kMKHeight));
    BOOL native = fabs(p.size.width - iw) < 0.5 && fabs(p.size.height - ih) < 0.5;
    CGContextSetInterpolationQuality(c, native ? kCGInterpolationNone : kCGInterpolationHigh);
    CGContextDrawImage(c, CGRectMake(p.origin.x, kMKHeight - p.origin.y - p.size.height, p.size.width, p.size.height), image);
    CGImageRef out = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return out;
}

static NSString *MKQuality(CGImageRef image, CGSize win) {
    CGRect p = MKPlace(win);
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGFloat d = p.size.width - (CGFloat)w;
    NSString *kind = fabs(d) <= 1 ? @"原寸" : (d > 0 ? @"拡大" : @"縮小");
    return [NSString stringWithFormat:@"%@ 元画素%zu×%zu", kind, w, h];
}

static void MKAim(CGEventRef e, CGPoint p, CGWindowID wid) {
    CGEventSetLocation(e, p);
    CGEventSetFlags(e, (CGEventFlags)0); // Link chords hold control+option+shift; never leak them
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    CGEventSetIntegerValueField(e, (CGEventField)51, wid); // event window number, undocumented
}

typedef void (*MKSetPointFn)(CGEventRef, CGPoint);

// Undocumented, NULL when missing. A miss is looked up again next time.
static MKSetPointFn MKSetPoint(void) {
    static _Atomic(MKSetPointFn) known;
    MKSetPointFn fn = known;
    if (!fn) known = fn = (MKSetPointFn)dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
    return fn;
}

// The point inside the window, from its top-left corner. Skipped when missing: scrolls do without, a new press does not.
static void MKSetWindowPoint(CGEventRef e, CGPoint local) {
    MKSetPointFn fn = MKSetPoint();
    if (fn) fn(e, local);
}

// Printable Unicode only. Private use is refused too: AppKit reads U+F700... as arrow and delete keys.
static BOOL MKPrintable(UTF32Char c) {
    if ((c >= 0xD800 && c <= 0xF8FF) || (c >= 0xFDD0 && c <= 0xFDEF) || (c & 0xFFFE) == 0xFFFE || c >= 0xF0000) return NO;
    if (c == 0x200C || c == 0x200D || (c >= 0xE0020 && c <= 0xE007F)) return YES; // joiners and flag tags inside emoji
    return ![NSCharacterSet.controlCharacterSet longCharacterIsMember:c] && ![NSCharacterSet.newlineCharacterSet longCharacterIsMember:c];
}

// Splits text between whole characters into pieces one key event can carry. nil refuses all of it.
enum { kMKPiece = 20 }; // UTF-16 units; longer event strings may be truncated
static NSArray<NSString *> *MKPieces(NSString *text) {
    NSUInteger n = text.length, count = 0;
    for (NSUInteger i = 0; i < n; i++, count++) {
        UTF32Char c = [text characterAtIndex:i];
        if (CFStringIsSurrogateHighCharacter((UniChar)c) && i + 1 < n && CFStringIsSurrogateLowCharacter([text characterAtIndex:i + 1]))
            c = CFStringGetLongCharacterForSurrogatePair((UniChar)c, [text characterAtIndex:++i]);
        if (!MKPrintable(c)) return nil;
    }
    if (count < 1 || count > 96) return nil;
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger from = 0, end = 0;
    while (end < n) {
        NSUInteger next = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:end]);
        if (next - end > kMKPiece) return nil;
        if (next - from > kMKPiece) { [out addObject:[text substringWithRange:NSMakeRange(from, end - from)]]; from = end; }
        end = next;
    }
    [out addObject:[text substringFromIndex:from]];
    return out;
}

// ---- Pad keys --------------------------------------------------------------
static const int kMKPadMark = 0x5A6; // y of every valid padKey and padBurst
static const double kMKPadWait = 0.5; // each key waits at most this long for the modifiers
static const double kMKPadPoll = 0.005; // how often a waiting key looks whether the modifiers are up
static const double kMKPadWatch = 0.02; // and, while they are held, whether the target is still fine
static const double kMKPadLook = 0.3; // a full look at the target app counts this long, as long as its mark stays the same
static const double kMKPadSlow = 0.1; // answers that took longer than this may be out of date: no key goes out before another look
static const double kMKPadSteer = 1; // after an arrow, return, esc or tab a slow target may still move the focus because of it
static const double kMKPadStale = 1.5; // no key goes out later than this after it came in, however long the target took to answer
static const double kMKHaasWait = 0.3; // a Haas request gives the keys of the link this long to come up, then goes out anyway
static const double kMKHaasStale = 1.5; // but never this late, whatever held it up
static const double kMKHaasLook = 0.3; // no further optional question to the target app after this long
static const double kMKHaasGap = 0.8; // a second toggle this soon is a double tap: it would undo the first
static const double kMKHaasBusy = 3; // a CLI that hangs blocks further requests only this long
enum { kMKPadKeys = 8, kMKPadToggle = 10, kMKPadCancel = 11, kMKPadChord = 12, kMKPadZoomIn = 17, kMKPadLast = 18 };
static NSString *const kMKHaasID = @"dev.foxn2000.haas-dictation";

// Virtual key code of pad keys 1 to 9 and 12 to 18 and the flags a keyboard itself sends with them. Only 12 to 18 carry
// a modifier: command, for copy, paste, cut, select all, undo and zoom out, and command + shift for zoom in.
static BOOL MKPadKey(int x, CGKeyCode *code, CGEventFlags *flags) {
    static const CGKeyCode codes[9] = { kVK_LeftArrow, kVK_DownArrow, kVK_UpArrow, kVK_RightArrow, kVK_Delete,
                                        kVK_ForwardDelete, kVK_Return, kVK_Escape, kVK_Tab };
    static const CGKeyCode chords[7] = { kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_A, kVK_ANSI_Z, kVK_ANSI_Minus, kVK_ANSI_Minus };
    if (x >= kMKPadChord && x <= kMKPadLast) {
        *code = chords[x - kMKPadChord];
        *flags = kCGEventFlagMaskCommand | (x == kMKPadZoomIn ? kCGEventFlagMaskShift : 0);
        return YES;
    }
    if (x < 1 || x > 9) return NO;
    *code = codes[x - 1];
    *flags = x <= 4 ? kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn : x == 6 ? kCGEventFlagMaskSecondaryFn : (CGEventFlags)0;
    return YES;
}

// The 1 to 3 pad keys of a burst, first to last: (a<<8)|(b<<4)|c, each 1 to 6, only places at the end may be 0. nil for anything
// else. Return, esc, tab and Haas (7 to 11) are never part of one.
static NSArray<NSNumber *> *MKBurst(int x) {
    if (x < 0x100 || x > 0x666) return nil;
    int a = x >> 8, b = (x >> 4) & 15, c = x & 15;
    if (b > 6 || c > 6 || (c && !b)) return nil;
    return c ? @[@(a), @(b), @(c)] : b ? @[@(a), @(b)] : @[@(a)];
}

// The executable to hand a request to: what is running must be the main executable its own Haas bundle names. nil otherwise.
static NSURL *MKHaasExecutable(NSURL *bundleURL, NSURL *running) {
    if (!bundleURL.isFileURL || !running.isFileURL) return nil;
    NSURL *root = bundleURL.URLByResolvingSymlinksInPath, *exe = running.URLByResolvingSymlinksInPath;
    NSBundle *bundle = [NSBundle bundleWithURL:root];
    if (![bundle.bundleIdentifier isEqualToString:kMKHaasID]) return nil;
    if (![bundle.executableURL.URLByResolvingSymlinksInPath.path isEqualToString:exe.path]) return nil;
    if (![exe.path hasPrefix:[root.path stringByAppendingString:@"/Contents/MacOS/"]]) return nil;
    BOOL folder = NO;
    NSFileManager *files = NSFileManager.defaultManager;
    return [files fileExistsAtPath:exe.path isDirectory:&folder] && !folder && [files isExecutableFileAtPath:exe.path] ? exe : nil;
}

static double MKNow(void);

// ---- System access. Tests replace this whole class. -----------------------
@interface MKWorld : NSObject
@property (nonatomic, readonly) CGWindowID wid;
@property (nonatomic, readonly) pid_t pid;
- (NSString *)blocked; // nil when permitted and unlocked
- (NSArray<NSDictionary *> *)choices;
- (NSString *)attach:(NSDictionary *)choice; // nil on success
- (BOOL)axFrame:(CGRect *)out;
- (BOOL)cgFrame:(CGRect *)out; // NO when closed or hidden
- (void)setFrame:(CGRect)r;
- (void)raise;
- (BOOL)frontmost;
- (int)focus; // 1 target focused, 0 may ask for focus, -1 unsafe
- (BOOL)clearAt:(CGPoint)p;
- (id)editor; // focused ordinary text field of the target, nil when anything is unclear
- (BOOL)keyable; // a plain key would reach the target window and nothing protected. Needs no text field: Rex may not report one
- (NSArray *)keyMark; // what the answer of keyable hangs on, from a few quick questions, the focused element first. Equal marks: nothing came or went. nil when unclear or protected
- (int)haasTrouble; // why no toggle may go out for the target: 0 nothing, 5 the focus is elsewhere, 6 something protected or a dialog
- (NSArray<NSRunningApplication *> *)haasApps;
- (BOOL)haasBusy; // the last request is still being handed over
- (int)haas:(BOOL)cancel; // hands over one request at once, see haasReply for the result
- (BOOL)modifiers; // control, option, shift or command is held
- (BOOL)converts; // the input mode (kana) could turn ASCII into something else
- (void)post:(CGEventRef)e;
- (void)capture:(void (^)(CGImageRef image))image fail:(void (^)(NSString *message))fail;
- (void)endCapture;
@end

typedef AXError (*MKGetWindowFn)(AXUIElementRef, CGWindowID *);

static MKGetWindowFn MKGetWindow(void) {
    static MKGetWindowFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fn = (MKGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow"); });
    return fn;
}

static id MKAttr(AXUIElementRef e, CFStringRef key) {
    CFTypeRef v = NULL;
    if (!e || AXUIElementCopyAttributeValue(e, key, &v) != kAXErrorSuccess || !v) return nil;
    return CFBridgingRelease(v);
}

// NO when the value is unknown (timeout, dead element) rather than absent.
static BOOL MKKnown(id e, CFStringRef key, id *out) {
    CFTypeRef v = NULL;
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)e, 0.5);
    AXError r = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, key, &v);
    *out = v ? CFBridgingRelease(v) : nil;
    return r == kAXErrorSuccess || r == kAXErrorNoValue || r == kAXErrorAttributeUnsupported;
}

// For optional yes/no attributes: YES only when known to be absent or false.
static BOOL MKOff(id e, CFStringRef key) {
    id v = nil;
    return MKKnown(e, key, &v) && (!v || ([v isKindOfClass:NSNumber.class] && ![v boolValue]));
}

// For attributes an app may leave out: the value, nil when absent or unknown. Asks nothing once the time is up.
static id MKHint(id e, CFStringRef key, double until) {
    id v = nil;
    if (!e || CFGetTypeID((__bridge CFTypeRef)e) != AXUIElementGetTypeID() || MKNow() > until) return nil;
    return MKKnown(e, key, &v) ? v : nil;
}

static BOOL MKYes(id v) { return [v isKindOfClass:NSNumber.class] && [v boolValue]; }

static CGWindowID MKWindowID(id element) {
    MKGetWindowFn fn = MKGetWindow();
    CGWindowID wid = 0;
    if (!fn || !element || CFGetTypeID((__bridge CFTypeRef)element) != AXUIElementGetTypeID()) return 0;
    return fn((__bridge AXUIElementRef)element, &wid) == kAXErrorSuccess ? wid : 0;
}

static BOOL MKAXFrame(AXUIElementRef e, CGRect *out) {
    id p = MKAttr(e, kAXPositionAttribute), s = MKAttr(e, kAXSizeAttribute);
    if (!p || !s || CFGetTypeID((__bridge CFTypeRef)p) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)s) != AXValueGetTypeID()) return NO;
    CGRect r = CGRectZero;
    if (!AXValueGetValue((__bridge AXValueRef)p, kAXValueTypeCGPoint, &r.origin) ||
        !AXValueGetValue((__bridge AXValueRef)s, kAXValueTypeCGSize, &r.size)) return NO;
    *out = r;
    return YES;
}

static NSArray *MKWindows(AXUIElementRef app) {
    id list = MKAttr(app, kAXWindowsAttribute);
    return [list isKindOfClass:NSArray.class] ? list : @[];
}

static BOOL MKStandard(AXUIElementRef w) {
    id sub = MKAttr(w, kAXSubroleAttribute);
    return [sub isKindOfClass:NSString.class] && [sub isEqualToString:(__bridge NSString *)kAXStandardWindowSubrole] &&
           ![MKAttr(w, kAXMinimizedAttribute) boolValue] && ![MKAttr(w, CFSTR("AXFullScreen")) boolValue];
}

static BOOL MKCGFrame(CGWindowID wid, pid_t pid, CGRect *out) {
    if (!wid) return NO;
    NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    for (NSDictionary *d in list) {
        if ([d[(__bridge NSString *)kCGWindowNumber] unsignedIntValue] != wid) continue;
        if ([d[(__bridge NSString *)kCGWindowOwnerPID] intValue] != pid) return NO;
        if (![d[(__bridge NSString *)kCGWindowIsOnscreen] boolValue]) return NO;
        if ([d[(__bridge NSString *)kCGWindowLayer] intValue] != 0) return NO;
        NSDictionary *b = d[(__bridge NSString *)kCGWindowBounds];
        return b && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)b, out);
    }
    return NO;
}

@interface MKSink : NSObject <SCStreamOutput, SCStreamDelegate>
@property (nonatomic, copy) void (^image)(CGImageRef image);
@property (nonatomic, copy) void (^fail)(void);
@end

// Drawing runs on its own queue and only ever sees the newest frame. Older undrawn frames are
// released at once, so a slow draw lowers the frame rate instead of adding delay.
@implementation MKSink {
    dispatch_queue_t _work;
    id _next; // CMSampleBufferRef, guarded by @synchronized(self)
    BOOL _busy; // guarded by @synchronized(self)
}
- (instancetype)init {
    if ((self = [super init])) _work = dispatch_queue_create("minikvm.hub.draw",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    return self;
}
- (void)drain {
    for (;;) @autoreleasepool {
        id sample = nil;
        @synchronized (self) {
            sample = _next;
            _next = nil;
            if (!sample) { _busy = NO; return; }
        }
        [self draw:(__bridge CMSampleBufferRef)sample];
    }
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
    CFArrayRef all = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (!all || CFArrayGetCount(all) < 1) return;
    NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(all, 0);
    NSNumber *status = info[SCStreamFrameInfoStatus];
    if (!status || status.integerValue != SCFrameStatusComplete) return;
    @synchronized (self) {
        _next = (__bridge id)sample;
        if (_busy) return;
        _busy = YES;
    }
    dispatch_async(_work, ^{ [self drain]; });
}
- (void)draw:(CMSampleBufferRef)sample {
    CFArrayRef all = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (!all || CFArrayGetCount(all) < 1) return;
    NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(all, 0);
    CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sample);
    if (!px || CVPixelBufferGetPixelFormatType(px) != kCVPixelFormatType_32BGRA) return;
    if (CVPixelBufferLockBaseAddress(px, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    size_t w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(px), w, h, 8, CVPixelBufferGetBytesPerRow(px), cs,
                                           (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    CGImageRef full = c ? CGBitmapContextCreateImage(c) : NULL;
    if (full) {
        // Crop only when the stream says the window does not fill the surface.
        CGRect r = CGRectZero, bounds = CGRectMake(0, 0, w, h);
        NSDictionary *rect = info[SCStreamFrameInfoContentRect];
        CGFloat k = [info[SCStreamFrameInfoScaleFactor] doubleValue];
        if (!(k > 0)) k = 1;
        CGImageRef part = NULL;
        if (rect && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)rect, &r)) {
            CGRect q = CGRectMake(r.origin.x * k, r.origin.y * k, r.size.width * k, r.size.height * k);
            if (!MKNear(q, bounds, 3) && !MKNear(r, bounds, 3)) {
                q = CGRectIntersection(CGRectIntegral(q), bounds);
                if (!CGRectIsEmpty(q)) part = CGImageCreateWithImageInRect(full, q);
            }
        }
        void (^image)(CGImageRef) = self.image;
        if (image) image(part ?: full);
        CGImageRelease(part);
        CGImageRelease(full);
    }
    CGContextRelease(c);
    CVPixelBufferUnlockBaseAddress(px, kCVPixelBufferLock_ReadOnly);
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    void (^fail)(void) = self.fail;
    if (fail) fail();
}
@end

@implementation MKWorld {
    pid_t _pid;
    CGWindowID _wid;
    id _app; // AXUIElementRef
    id _win; // AXUIElementRef
    NSRunningApplication *_running;
    SCStream *_stream;
    MKSink *_sink;
    NSUInteger _token; // main thread only
    NSTask *_handover; // the last Haas CLI call
    double _handed; // when it was launched
}
@synthesize wid = _wid, pid = _pid;

- (NSString *)blocked {
    if (!AXIsProcessTrusted()) return @"アクセシビリティの許可が必要です";
    if (!CGPreflightScreenCaptureAccess()) return @"画面収録の許可が必要です";
    NSDictionary *s = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    if (!s || ![s[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue] || [s[@"CGSSessionScreenIsLocked"] boolValue])
        return @"Macの画面がロックされています";
    return nil;
}

- (NSArray<NSDictionary *> *)choices {
    NSMutableArray *out = [NSMutableArray array];
    if (!AXIsProcessTrusted() || !MKGetWindow()) return out;
    NSArray<NSRunningApplication *> *apps = NSWorkspace.sharedWorkspace.runningApplications;
    for (NSInteger role = 1; role <= 3; role++) {
        for (NSRunningApplication *run in MKCandidates(apps, role)) {
            pid_t pid = run.processIdentifier;
            NSString *bundle = run.bundleIdentifier;
            if (!bundle.length || pid <= 0) continue; // quit since the check
            id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
            AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 0.5);
            for (id w in MKWindows((__bridge AXUIElementRef)app)) {
                CGWindowID wid = MKWindowID(w);
                CGRect r = CGRectZero;
                if (!wid || !MKStandard((__bridge AXUIElementRef)w) || !MKCGFrame(wid, pid, &r)) continue;
                if (r.size.width < 200 || r.size.height < 200) continue;
                id title = MKAttr((__bridge AXUIElementRef)w, kAXTitleAttribute);
                if (![title isKindOfClass:NSString.class] || ![title length]) title = run.localizedName ?: @"名称なし";
                [out addObject:MKChoice(role, title, pid, wid, bundle)];
            }
        }
    }
    return out;
}

- (NSRunningApplication *)running:(pid_t)pid { return [NSRunningApplication runningApplicationWithProcessIdentifier:pid]; }

- (NSString *)attach:(NSDictionary *)choice {
    pid_t pid = [choice[@"pid"] intValue];
    CGWindowID wid = [choice[@"wid"] unsignedIntValue];
    if (!MKGetWindow() || !wid) return @"ウィンドウを正確に特定できないため中止しました";
    NSRunningApplication *run = [self running:pid];
    if (!MKSame(choice, run)) return @"選んだアプリが見つかりません。選び直してください";
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 0.5);
    for (id w in MKWindows((__bridge AXUIElementRef)app)) {
        if (MKWindowID(w) != wid) continue;
        AXUIElementRef e = (__bridge AXUIElementRef)w;
        Boolean pos = false, size = false;
        AXUIElementIsAttributeSettable(e, kAXPositionAttribute, &pos);
        AXUIElementIsAttributeSettable(e, kAXSizeAttribute, &size);
        if (!MKStandard(e) || !pos || !size) return @"このウィンドウは配置を変更できません";
        AXUIElementSetMessagingTimeout(e, 0.5);
        _pid = pid; _wid = wid; _app = app; _win = w; _running = run;
        return nil;
    }
    return @"選んだウィンドウが見つかりません。選び直してください";
}

- (BOOL)axFrame:(CGRect *)out {
    return _win && MKWindowID(_win) == _wid && MKAXFrame((__bridge AXUIElementRef)_win, out);
}

- (BOOL)cgFrame:(CGRect *)out {
    return _running && !_running.terminated && MKCGFrame(_wid, _pid, out);
}

- (void)setFrame:(CGRect)r {
    if (!_win || !_wid || MKWindowID(_win) != _wid) return;
    AXUIElementRef e = (__bridge AXUIElementRef)_win;
    AXValueRef p = AXValueCreate(kAXValueTypeCGPoint, &r.origin), s = AXValueCreate(kAXValueTypeCGSize, &r.size);
    // Twice: the first size may be clamped by the display the window is leaving.
    for (int i = 0; p && s && i < 2; i++) {
        AXUIElementSetAttributeValue(e, kAXPositionAttribute, p);
        AXUIElementSetAttributeValue(e, kAXSizeAttribute, s);
    }
    if (p) AXUIElementSetAttributeValue(e, kAXPositionAttribute, p);
    if (p) CFRelease(p);
    if (s) CFRelease(s);
}

- (void)raise {
    if (!_win || MKWindowID(_win) != _wid) return;
    AXUIElementPerformAction((__bridge AXUIElementRef)_win, kAXRaiseAction);
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)_win, kAXMainAttribute, kCFBooleanTrue);
    [_running activateWithOptions:0];
    if (![self frontmost]) AXUIElementSetAttributeValue((__bridge AXUIElementRef)_app, kAXFrontmostAttribute, kCFBooleanTrue);
}

- (NSRunningApplication *)front { return NSWorkspace.sharedWorkspace.frontmostApplication; }

- (BOOL)frontmost {
    return _pid > 0 && [self front].processIdentifier == _pid;
}

- (int)focus {
    NSRunningApplication *front = [self front];
    if (!front || !_win) return -1;
    if (front.processIdentifier != _pid) {
        // Leave password and permission dialogs alone.
        BOOL ordinary = front.activationPolicy == NSApplicationActivationPolicyRegular || front.processIdentifier == getpid();
        return ordinary ? 0 : -1;
    }
    return MKWindowID(MKAttr((__bridge AXUIElementRef)_app, kAXFocusedWindowAttribute)) == _wid ? 1 : 0;
}

// NO when another window of the same app (menu, dialog) covers the point: it is not in the picture.
- (BOOL)clearAt:(CGPoint)p {
    NSArray *above = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements, _wid));
    if (!above) return NO;
    for (NSDictionary *d in above) {
        if ([d[(__bridge NSString *)kCGWindowOwnerPID] intValue] != _pid) continue;
        if ([d[(__bridge NSString *)kCGWindowAlpha] doubleValue] < 0.01) continue;
        CGRect r = CGRectZero;
        NSDictionary *b = d[(__bridge NSString *)kCGWindowBounds];
        if (b && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)b, &r) && CGRectContainsPoint(r, p)) return NO;
    }
    return YES;
}

// The target window has the focus, secure input is off, and the app shows no dialog or sheet: those are not in the picture.
- (BOOL)plain {
    if (IsSecureEventInputEnabled() || [self focus] != 1 || !MKStandard((__bridge AXUIElementRef)_win)) return NO;
    NSArray *windows = MKWindows((__bridge AXUIElementRef)_app), *children = MKAttr((__bridge AXUIElementRef)_win, kAXChildrenAttribute);
    if (!windows.count || ![children isKindOfClass:NSArray.class]) return NO;
    id v = nil;
    for (id w in windows) {
        if (!MKOff(w, kAXModalAttribute) || !MKKnown(w, kAXSubroleAttribute, &v)) return NO;
        if ([v isEqual:(__bridge id)kAXDialogSubrole] || [v isEqual:(__bridge id)kAXSystemDialogSubrole]) return NO;
    }
    for (id c in children)
        if (!MKKnown(c, kAXRoleAttribute, &v) || !v || [v isEqual:(__bridge id)kAXSheetRole]) return NO;
    return YES;
}

- (BOOL)keyable {
    id e = nil, v = nil;
    if (![self plain] || !MKKnown(_app, kAXFocusedUIElementAttribute, &e)) return NO;
    if (e) { // an app that reports none is fine: its window has the focus, and password fields turn secure input on
        if (CFGetTypeID((__bridge CFTypeRef)e) != AXUIElementGetTypeID()) return NO;
        if (!MKKnown(e, kAXWindowAttribute, &v) || (v && MKWindowID(v) != _wid)) return NO;
        if (!MKKnown(e, kAXSubroleAttribute, &v) || [v isEqual:(__bridge id)kAXSecureTextFieldSubrole]) return NO;
        if (!MKOff(e, CFSTR("AXContainsProtectedContent"))) return NO;
    }
    return !IsSecureEventInputEnabled(); // the queries above take time
}

// The focused element, its kind, and the windows of the app above the target: a dialog, sheet or menu that opens is one more.
// The same few questions however many windows and parts the app has. It never allows a key by itself, see padLook.
- (NSArray *)keyMark {
    id e = nil, kind = nil;
    if (!_app || !MKKnown(_app, kAXFocusedUIElementAttribute, &e)) return nil;
    if (e && (CFGetTypeID((__bridge CFTypeRef)e) != AXUIElementGetTypeID() || !MKKnown(e, kAXSubroleAttribute, &kind) ||
              [kind isEqual:(__bridge id)kAXSecureTextFieldSubrole])) return nil;
    if (e && !MKOff(e, CFSTR("AXContainsProtectedContent"))) return nil; // the same element can become protected at any time
    NSArray *above = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements, _wid));
    if (!above) return nil;
    NSMutableArray *mark = [NSMutableArray arrayWithObjects:e ?: NSNull.null, kind ?: NSNull.null, nil];
    for (NSDictionary *d in above)
        if ([d[(__bridge NSString *)kCGWindowOwnerPID] intValue] == _pid) [mark addObject:d[(__bridge NSString *)kCGWindowNumber] ?: NSNull.null];
    return IsSecureEventInputEnabled() ? nil : mark; // the queries above take time
}

- (NSArray<NSRunningApplication *> *)haasApps { return [NSRunningApplication runningApplicationsWithBundleIdentifier:kMKHaasID]; }

// Haas gets a command, never a key, so unlike keyable this refuses only what is known to be wrong. What an app does not
// report (Electron, terminals) and its other windows, dialogs included, do not matter. The focus on the target always does.
- (int)haasTrouble {
    if ([self frontmost]) {
        double until = MKNow() + kMKHaasLook;
        id e = MKHint(_app, kAXFocusedUIElementAttribute, until);
        if ([MKHint(e, kAXSubroleAttribute, until) isEqual:(__bridge id)kAXSecureTextFieldSubrole]) return 6;
        if (MKYes(MKHint(e, CFSTR("AXContainsProtectedContent"), until)) || MKYes(MKHint(_win, kAXModalAttribute, until))) return 6;
        id children = MKHint(_win, kAXChildrenAttribute, until), windows = MKHint(_app, kAXWindowsAttribute, until);
        if ([children isKindOfClass:NSArray.class])
            for (id c in children) if ([MKHint(c, kAXRoleAttribute, until) isEqual:(__bridge id)kAXSheetRole]) return 6;
        if ([windows isKindOfClass:NSArray.class]) // a modal window blocks the target too
            for (id w in windows) if (MKYes(MKHint(w, kAXModalAttribute, until))) return 6;
        CGWindowID wid = MKWindowID(MKHint(e, kAXWindowAttribute, until));
        if (wid && wid != _wid) return 5;
    }
    int focus = [self focus]; // last, with secure input: the queries above take time
    if (focus < 0 || IsSecureEventInputEnabled()) return 6;
    return focus == 1 && [self frontmost] ? 0 : 5;
}

- (BOOL)haasBusy { return _handover.running && MKNow() - _handed < kMKHaasBusy; }

// Only ever talks to a Haas that is running already, through its own executable and with one fixed argument.
- (int)haas:(BOOL)cancel {
    NSRunningApplication *haas = nil;
    for (NSRunningApplication *run in [self haasApps]) {
        if (run.terminated || run.processIdentifier <= 0 || ![run.bundleIdentifier isEqualToString:kMKHaasID]) continue;
        if (haas) return 3; // unclear which one would answer
        haas = run;
    }
    if (!haas) return 2;
    NSURL *exe = MKHaasExecutable(haas.bundleURL, haas.executableURL);
    if (!exe) return 4;
    NSTask *task = [NSTask new];
    task.executableURL = exe;
    task.arguments = @[cancel ? @"--cancel" : @"--toggle-transcription"];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (haas.terminated) return 2; // without a running Haas the launch would start the app itself
    if (![task launchAndReturnError:NULL]) return 4;
    _handover = task;
    _handed = MKNow();
    return 1;
}

- (id)editor {
    if (![self plain]) return nil;
    id v = nil;
    id e = MKAttr((__bridge AXUIElementRef)_app, kAXFocusedUIElementAttribute);
    if (!e || CFGetTypeID((__bridge CFTypeRef)e) != AXUIElementGetTypeID()) return nil;
    if (!MKKnown(e, kAXWindowAttribute, &v) || !v || MKWindowID(v) != _wid) return nil;
    NSArray *roles = @[(__bridge id)kAXTextFieldRole, (__bridge id)kAXTextAreaRole, (__bridge id)kAXComboBoxRole];
    if (!MKKnown(e, kAXRoleAttribute, &v) || !v || ![roles containsObject:v]) return nil;
    if (!MKKnown(e, kAXSubroleAttribute, &v) || [v isEqual:(__bridge id)kAXSecureTextFieldSubrole]) return nil;
    if (!MKOff(e, CFSTR("AXContainsProtectedContent"))) return nil;
    return IsSecureEventInputEnabled() ? nil : e; // the queries above take time
}

- (BOOL)modifiers {
    CGEventFlags held = CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) | CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    return (held & (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift | kCGEventFlagMaskCommand)) != 0;
}

- (BOOL)converts {
    id source = CFBridgingRelease(TISCopyCurrentKeyboardInputSource());
    CFBooleanRef ascii = source ? TISGetInputSourceProperty((__bridge TISInputSourceRef)source, kTISPropertyInputSourceIsASCIICapable) : NULL;
    return !ascii || !CFBooleanGetValue(ascii);
}

- (void)post:(CGEventRef)e {
    if (e && _pid > 0 && _running && !_running.terminated) CGEventPostToPid(_pid, e);
}

- (void)capture:(void (^)(CGImageRef))image fail:(void (^)(NSString *))fail {
    NSUInteger token = ++_token;
    pid_t pid = _pid;
    CGWindowID wid = _wid;
    __weak MKWorld *weak = self;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MKWorld *me = weak;
            if (!me || me->_token != token) return;
            SCWindow *target = nil;
            for (SCWindow *w in content.windows)
                if (w.windowID == wid && w.owningApplication.processID == pid) { target = w; break; }
            if (!target) { fail(@"選んだウィンドウを撮影できません"); return; }
            [me open:target token:token image:image fail:fail];
        });
    }];
}

- (void)open:(SCWindow *)target token:(NSUInteger)token image:(void (^)(CGImageRef))image fail:(void (^)(NSString *))fail {
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
    CGFloat k = filter.pointPixelScale > 0 ? filter.pointPixelScale : 1;
    CGSize size = filter.contentRect.size;
    if (!(size.width > 0) || !(size.height > 0)) size = target.frame.size;
    SCStreamConfiguration *cfg = [SCStreamConfiguration new];
    cfg.width = (size_t)lround(size.width * k);
    cfg.height = (size_t)lround(size.height * k);
    cfg.pixelFormat = kCVPixelFormatType_32BGRA;
    cfg.colorSpaceName = kCGColorSpaceSRGB;
    cfg.minimumFrameInterval = CMTimeMake(1, kMKFPS);
    cfg.queueDepth = 3; // one drawing, one waiting, one being filled
    cfg.showsCursor = NO;
    cfg.capturesAudio = NO;
    cfg.scalesToFit = NO;
    cfg.preservesAspectRatio = YES;
    cfg.captureResolution = SCCaptureResolutionBest;
    cfg.ignoreShadowsSingleWindow = YES;
    cfg.ignoreGlobalClipSingleWindow = YES;
    cfg.shouldBeOpaque = YES;
    if ([cfg respondsToSelector:NSSelectorFromString(@"setIncludeChildWindows:")]) [cfg setValue:@NO forKey:@"includeChildWindows"];

    __weak MKWorld *weak = self;
    void (^failed)(NSString *) = ^(NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MKWorld *me = weak;
            if (me && me->_token == token) fail(message);
        });
    };
    MKSink *sink = [MKSink new];
    sink.image = image;
    sink.fail = ^{ failed(@"ウィンドウの撮影が止まりました"); };
    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:cfg delegate:sink];
    NSError *error = nil;
    dispatch_queue_t queue = dispatch_queue_create("minikvm.hub.frames",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    if (!stream || ![stream addStreamOutput:sink type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:&error]) {
        failed(@"ウィンドウの撮影を準備できません");
        return;
    }
    _sink = sink;
    _stream = stream;
    [stream startCaptureWithCompletionHandler:^(NSError *startError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MKWorld *me = weak;
            if (!me || me->_token != token) { // stopped while starting
                if (!startError) [stream stopCaptureWithCompletionHandler:^(NSError *ignored) { (void)sink; }];
                return;
            }
            if (startError) fail(@"ウィンドウの撮影を開始できません");
        });
    }];
}

- (void)endCapture {
    _token++;
    SCStream *stream = _stream;
    MKSink *sink = _sink;
    _stream = nil;
    _sink = nil;
    if (stream) [stream stopCaptureWithCompletionHandler:^(NSError *ignored) { (void)stream; (void)sink; }];
}
@end

// ---- Hub ------------------------------------------------------------------
typedef NS_ENUM(int, MKState) { MKIdle, MKPlacing, MKOpening, MKLive, MKDone };

@interface MKHub ()
@property (readwrite, copy) NSString *scrollStatus;
@end

@implementation MKHub {
    MKWorld *_world;
    MKState _state;
    void (^_frame)(CGImageRef, NSString *);
    void (^_error)(NSString *);
    CGRect _area, _screen, _target, _original, _placed, _seen;
    CGDirectDisplayID _display;
    BOOL _moved, _centered;
    BOOL _waiting, _again; // placed but not focused yet; the one more raise was used
    int _stable;
    double _since, _delivered, _refocused;
    NSTimer *_settle, *_health, *_scroll, *_release;
    // scroll animation
    double _total, _began, _duration;
    double _ticked; // the last tick, or where the motion started if that is later
    int _sent;
    BOOL _open; // "began" was posted and "ended" was not
    BOOL _flow; // the motion comes from flow packets
    BOOL _side; // the motion is horizontal, from hflow packets
    CGPoint _scrollPoint;
    // held button
    BOOL _held, _right;
    CGPoint _heldPoint;
    // one text waiting for the chord modifiers to come up
    NSTimer *_typing;
    NSArray<NSString *> *_pieces;
    id _editor;
    double _typeUntil;
    // or, in the same place, pad keys
    NSMutableArray<NSArray<NSNumber *> *> *_keys; // pad key and its own deadline, oldest first
    double _padWatched; // the last look at the target for waiting keys
    NSArray *_padMark; // the mark at the last full look at the target app that found it safe, nil when the next look must be full
    double _padLooked; // when that look ended
    BOOL _padSlow; // the last look took too long, so another one has to confirm it
    double _padSteered; // the last key of ours that may move the focus by itself
    // one Haas request, apart from text and keys
    NSTimer *_asking;
    int _haas; // kMKPadToggle or kMKPadCancel, 0 for none
    double _haasSince; // when it came in, before the first look at the target
    double _toggled; // when the last toggle was handed over
    // guarded by @synchronized(self)
    NSUInteger _gen;
    CGImageRef _latest;
    NSString *_latestQuality;
    BOOL _scheduled;
    // main thread
    CGImageRef _last;
    NSString *_lastQuality;
}

static double MKNow(void) { return NSProcessInfo.processInfo.systemUptime; }

- (instancetype)init { return [self initWithWorld:[MKWorld new]]; }

- (instancetype)initWithWorld:(MKWorld *)world {
    if ((self = [super init])) _world = world;
    return self;
}

- (void)dealloc {
    if (_state != MKDone) [self teardown];
    CGImageRelease(_latest);
    CGImageRelease(_last);
}

- (NSArray<NSDictionary *> *)choices { return [_world choices]; }

- (void)begin:(NSDictionary *)choice screen:(NSScreen *)screen frame:(void (^)(CGImageRef, NSString *))frame error:(void (^)(NSString *))error {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self begin:choice screen:screen frame:frame error:error]; });
        return;
    }
    NSScreen *primary = NSScreen.screens.firstObject;
    if (!screen || !primary) { if (error) error(@"表示先の画面が見つかりません"); return; }
    CGFloat top = NSMaxY(primary.frame);
    NSRect v = screen.visibleFrame, f = screen.frame;
    _display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    [self begin:choice area:CGRectMake(v.origin.x, top - NSMaxY(v), v.size.width, v.size.height)
           full:CGRectMake(f.origin.x, top - NSMaxY(f), f.size.width, f.size.height)
          scale:screen.backingScaleFactor frame:frame error:error];
}

- (void)begin:(NSDictionary *)choice area:(CGRect)area full:(CGRect)full scale:(CGFloat)scale
        frame:(void (^)(CGImageRef, NSString *))frame error:(void (^)(NSString *))error {
    if (_state != MKIdle) { if (error) error(@"この接続はすでに使われています"); return; }
    _frame = [frame copy];
    _error = [error copy];
    _state = MKPlacing;
    if (![choice isKindOfClass:NSDictionary.class] || ![choice[@"role"] isKindOfClass:NSNumber.class] ||
        ![choice[@"pid"] isKindOfClass:NSNumber.class] || ![choice[@"wid"] isKindOfClass:NSNumber.class] ||
        [choice[@"pid"] intValue] <= 0 || [choice[@"wid"] unsignedIntValue] == 0) {
        [self fail:@"ウィンドウの選択が正しくありません"];
        return;
    }
    NSString *problem = [_world blocked] ?: [_world attach:choice];
    if (problem) { [self fail:problem]; return; }
    CGRect cg = CGRectZero;
    if (![_world axFrame:&_original] || ![_world cgFrame:&cg] || !MKNear(_original, cg, 2)) {
        [self fail:@"ウィンドウの位置を確認できません"];
        return;
    }
    _area = area;
    _screen = full;
    _target = MKFit(area, scale);
    if (_target.size.width < 200 || _target.size.height < 200) { [self fail:@"表示先の画面が小さすぎます"]; return; }

    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(locked:) name:@"com.apple.screenIsLocked"
        object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    NSNotificationCenter *ws = NSWorkspace.sharedWorkspace.notificationCenter;
    [ws addObserver:self selector:@selector(locked:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [ws addObserver:self selector:@selector(locked:) name:NSWorkspaceWillSleepNotification object:nil];
    [ws addObserver:self selector:@selector(locked:) name:NSWorkspaceScreensDidSleepNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screensChanged:)
        name:NSApplicationDidChangeScreenParametersNotification object:nil];

    _moved = YES;
    [_world setFrame:_target];
    [_world raise];
    _since = MKNow();
    _seen = CGRectNull;
    _settle = [self every:0.08 run:^(MKHub *me) { [me settle]; }];
}

- (NSTimer *)every:(double)interval run:(void (^)(MKHub *me))run {
    __weak MKHub *weak = self;
    NSTimer *t = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        MKHub *me = weak;
        if (me) run(me); else [timer invalidate];
    }];
    [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
    return t;
}

- (void)settle {
    if (_state != MKPlacing) return;
    double elapsed = MKNow() - _since;
    if (elapsed > 2.5) { [self fail:@"ウィンドウの配置を合わせられませんでした"]; return; }
    CGRect ax = CGRectZero, cg = CGRectZero;
    if (![_world cgFrame:&cg]) { [self fail:@"ウィンドウが閉じられたか隠れました"]; return; }
    BOOL same = [_world axFrame:&ax] && MKNear(ax, cg, 1) && !CGRectIsNull(_seen) && MKNear(cg, _seen, 0.5);
    _seen = cg;
    _stable = same ? _stable + 1 : 0;
    if (_stable < 2 || (elapsed < 0.2 && !_waiting)) return;
    if (!_centered) {
        _centered = YES;
        // The app may refuse the size; keep what it allows and center that.
        CGRect want = MKCenter(cg.size, _area);
        if (!MKNear(cg, want, 1)) {
            _stable = 0;
            _since = MKNow();
            [_world setFrame:want];
            return;
        }
    }
    if (!CGRectContainsRect(CGRectInset(_screen, -2, -2), cg)) { [self fail:@"ウィンドウがこの画面に収まりません"]; return; }
    if (![self settledFocus]) return;
    [_settle invalidate];
    _settle = nil;
    _placed = cg;
    _state = MKOpening;
    _since = MKNow();
    _health = [self every:0.4 run:^(MKHub *me) { [me check]; }];

    NSUInteger gen = _gen;
    CGSize size = cg.size;
    __weak MKHub *weak = self;
    [_world capture:^(CGImageRef image) {
        CGImageRef out = MKCompose(image, size);
        if (!out) return;
        [weak offer:out quality:MKQuality(image, size) gen:gen];
        CGImageRelease(out);
    } fail:^(NSString *message) {
        MKHub *me = weak;
        if (me && me->_gen == gen) [me fail:message];
    }];
}

// Only while placing, so that the first scroll after a switch is not refused for want of focus. NO asks to look again.
// Raises once more, and only when the app is in front already and just another of its windows has the focus. Another app is
// waited for but left alone, a system dialog is not even waited for. In the end the picture is shown without focus too:
// looking needs none, and input checks for itself.
- (BOOL)settledFocus {
    int focus = [_world focus];
    BOOL front = [_world frontmost];
    if (focus < 0 || (focus == 1 && front)) return YES;
    if (!_waiting) { _waiting = YES; _since = MKNow(); } // time spent here is not the placement's
    else if (MKNow() - _since >= kMKFocusWait) return YES;
    if (focus == 0 && front && !_again) { _again = YES; [_world raise]; }
    return NO;
}

// Any thread. Keeps only the newest frame and at most one pending main-thread delivery.
- (void)offer:(CGImageRef)image quality:(NSString *)quality gen:(NSUInteger)gen {
    @synchronized (self) {
        if (_gen != gen) return;
        CGImageRetain(image);
        CGImageRelease(_latest);
        _latest = image;
        _latestQuality = quality;
        if (_scheduled) return;
        _scheduled = YES;
    }
    __weak MKHub *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weak take:gen]; });
}

- (void)take:(NSUInteger)gen {
    @synchronized (self) {
        if (_gen != gen) return;
        _scheduled = NO;
        if (!_latest) return;
        CGImageRelease(_last);
        _last = _latest;
        _latest = NULL;
        _lastQuality = _latestQuality;
    }
    if (_state == MKOpening) _state = MKLive;
    [self deliver];
}

- (void)deliver {
    if (_state != MKLive || !_last || !_frame) return;
    void (^frame)(CGImageRef, NSString *) = _frame;
    CGImageRef image = CGImageRetain(_last); // the callback may call stop
    _delivered = MKNow();
    frame(image, _lastQuality);
    CGImageRelease(image);
}

- (void)check {
    if (_state != MKOpening && _state != MKLive) return;
    NSString *problem = [_world blocked];
    CGRect now = CGRectZero;
    if (!problem && ![_world cgFrame:&now]) problem = @"ウィンドウが閉じられたか隠れました";
    if (!problem && !MKNear(now, _placed, 1)) problem = @"ウィンドウの位置か大きさが変わりました";
    if (!problem && _state == MKOpening && MKNow() - _since > 8) problem = @"ウィンドウの映像が届きません";
    if (problem) { [self fail:problem]; return; }
    if (MKNow() - _delivered > 0.35) [self deliver]; // static window: keep the App heartbeat alive
}

- (void)locked:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{ [self fail:@"Macがロックまたはスリープしました"]; });
}

- (void)screensChanged:(NSNotification *)note {
    if (!_display || _state == MKIdle || _state == MKDone) return;
    CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
    for (NSScreen *s in NSScreen.screens) {
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] != _display) continue;
        NSRect f = s.frame;
        if (MKNear(CGRectMake(f.origin.x, top - NSMaxY(f), f.size.width, f.size.height), _screen, 1)) return;
    }
    [self fail:@"表示先の画面構成が変わりました"];
}

- (void)fail:(NSString *)message {
    if (_state == MKDone || _state == MKIdle) return;
    void (^error)(NSString *) = _error;
    [self teardown];
    if (error) error(message);
}

- (void)stop {
    if (!NSThread.isMainThread) { dispatch_sync(dispatch_get_main_queue(), ^{ [self stop]; }); return; }
    if (_state == MKDone) return;
    [self stopScroll:@"接続を停止しました"];
    [self teardown];
}

// Also runs from dealloc: must not form weak references to self.
- (void)teardown {
    _state = MKDone;
    @synchronized (self) {
        _gen++;
        CGImageRelease(_latest);
        _latest = NULL;
        _scheduled = NO;
    }
    [self cancelText];
    [self endHaas:3]; // silent by now
    [self cancelScroll:@"接続が終わりました"];
    [self releaseButton];
    [_settle invalidate]; _settle = nil;
    [_health invalidate]; _health = nil;
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_world endCapture];
    if (_moved) { _moved = NO; [_world setFrame:_original]; }
    CGImageRelease(_last);
    _last = NULL;
    _frame = nil;
    _error = nil;
    _haasReply = nil;
}

// ---- Input ----------------------------------------------------------------
- (BOOL)steady {
    CGRect now = CGRectZero;
    return _state == MKLive && ![_world blocked] && [_world cgFrame:&now] && MKNear(now, _placed, 1);
}

// Why nothing may be posted at p right now, nil when all is clear. focus is set only when it was asked.
- (NSString *)problemAt:(CGPoint)p focus:(int *)focus {
    if (![self steady]) return @"ウィンドウの状態を確認できません";
    *focus = [_world focus];
    if (*focus != 1 || ![_world frontmost]) return @"対象ウィンドウが前面にありません";
    return [_world clearAt:p] ? nil : @"別の表示が重なっています";
}

- (BOOL)input:(NSString *)action x:(int)x y:(int)y {
    if (!NSThread.isMainThread || ![action isKindOfClass:NSString.class]) return NO;
    NSNumber *step = @{@"up": @160, @"down": @-160, @"fastUp": @590, @"fastDown": @-590}[action];
    int side = MKFlow(action, YES), flow = side ?: MKFlow(action, NO);
    BOOL scrolls = step || flow;
    BOOL pad = [action isEqualToString:@"padKey"], haas = pad && (x == kMKPadToggle || x == kMKPadCancel);
    if (haas) _lastHaasRefusal = 3;
    if (_state != MKLive) { if (scrolls) self.scrollStatus = @"拒否：接続中ではありません"; return NO; }
    if (haas && y == kMKPadMark) return !(_lastHaasRefusal = [self ask:x]);
    if (pad) return [self pad:y == kMKPadMark && x >= 1 && x <= kMKPadLast && !haas ? @[@(x)] : nil];
    if ([action isEqualToString:@"padBurst"]) return [self pad:y == kMKPadMark ? MKBurst(x) : nil];
    _padMark = nil; // a click or text may change what the target shows
    BOOL typing = _typing != nil;
    [self cancelText]; // any new action drops the waiting text, keys or toggle
    [self dropToggle];
    NSString *other = @"別の操作がありました";
    if ([action hasPrefix:@"text:"]) { [self stopScroll:other]; return !typing && !x && !y && [self type:[action substringFromIndex:5]]; }
    BOOL right = [action isEqualToString:@"right"], click = right || [action isEqualToString:@"tap"];
    CGPoint p = CGPointZero;
    int focus = 1;
    NSString *problem = (!click && !scrolls) || !MKMap(x, y, _placed, &p) ? @"操作できない位置です" : [self problemAt:p focus:&focus];
    if (!problem && _held) problem = @"ボタンを操作中です";
    if (problem) {
        [self stopScroll:other];
        if (scrolls) self.scrollStatus = [@"拒否："stringByAppendingString:problem];
        // Ask for focus again, but drop this action: the user must look and repeat it.
        if (focus == 0 && MKNow() - _refocused > 1) { _refocused = MKNow(); [_world raise]; }
        return NO;
    }
    if (click) { [self stopScroll:other]; return [self press:p right:right]; }
    if (!flow) return [self scroll:step.doubleValue at:p flow:NO side:NO];
    return [self scroll:flow * _placed.size.height / MKPlace(_placed.size).size.height at:p flow:YES side:side != 0]; // window points
}

// YES means accepted: sent once when the modifiers are up, or dropped. Never raises the target.
- (BOOL)type:(NSString *)text {
    NSArray *pieces = MKPieces(text);
    if (!pieces || _held || ![self steady] || [_world focus] != 1) return NO;
    NSCharacterSet *ascii = [NSCharacterSet characterSetWithRange:NSMakeRange(0x20, 0x5F)];
    if ([text rangeOfCharacterFromSet:ascii].length && [_world converts]) return NO;
    if (!(_editor = [self typeTarget])) return NO;
    _pieces = pieces;
    _typeUntil = MKNow() + 0.5;
    _typing = [self every:0.02 run:^(MKHub *me) { [me typeTick]; }];
    return YES;
}

- (BOOL)typeSafe {
    // The target may answer late and the Mac may be locked by then, so the lock is looked at after it and the clock last.
    return [_world focus] == 1 && [[self typeTarget] isEqual:_editor] && [self steady] && [_world frontmost] && MKNow() <= _typeUntil;
}

// The focused text field when the app reports one. Chrome, Electron apps and Rex report no focused element to a plain
// AX client, so then the same check as for pad keys: a plain key reaches the target and nothing is protected.
- (id)typeTarget {
    id e = [_world editor];
    return e ?: [_world keyable] ? [_world keyMark] : nil;
}

- (void)typeTick {
    if (![self typeSafe]) { [self cancelText]; return; }
    if ([_world modifiers]) return;
    NSArray *pieces = _pieces;
    _typeUntil = MKNow() + 1;
    for (NSUInteger i = 0; i < pieces.count; i++) {
        // An earlier piece may have moved the focus, so look again before each one.
        if (i && (![self typeSafe] || [_world modifiers])) break;
        if (![self key:pieces[i]]) break;
    }
    [self cancelText];
}

- (BOOL)key:(NSString *)piece {
    unichar units[kMKPiece];
    [piece getCharacters:units range:NSMakeRange(0, piece.length)];
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0, true), up = CGEventCreateKeyboardEvent(NULL, 0, false);
    BOOL ok = down && up;
    for (int i = 0; ok && i < 2; i++) {
        CGEventRef e = i ? up : down;
        CGEventSetFlags(e, (CGEventFlags)0);
        CGEventKeyboardSetUnicodeString(e, piece.length, units);
        [_world post:e];
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return ok;
}

- (void)cancelText {
    [_typing invalidate];
    _typing = nil;
    _pieces = nil;
    _editor = nil;
    _keys = nil;
    _padSlow = NO;
}

// YES means accepted, as for text. Keys tapped quickly wait together and go out in order. Any other pair is ambiguous, so
// neither goes out. Never raises the target. A burst is taken whole or not at all, nil is a bad request.
- (BOOL)pad:(NSArray<NSNumber *> *)keys {
    double began = MKNow(); // the first look at the target counts too: it can take long
    BOOL waiting = _typing || _haas == kMKPadToggle, joins = keys.count && _keys.count && _keys.count + keys.count <= kMKPadKeys;
    if (!joins) [self cancelText];
    [self dropToggle];
    [self stopScroll:@"別の操作がありました"];
    if (!keys.count || (waiting && !joins)) return NO;
    if (_held || ![self padLook]) { [self cancelText]; return NO; }
    _padWatched = MKNow();
    if (_padWatched - began > kMKPadStale) { [self cancelText]; return NO; }
    NSNumber *until = @(fmin(_padWatched + kMKPadWait, began + kMKPadStale));
    if (!joins) {
        _keys = [NSMutableArray array];
        _typing = [self every:kMKPadPoll run:^(MKHub *me) { [me padTick]; }];
    }
    for (NSNumber *x in keys) [_keys addObject:@[x, until]];
    return YES;
}

// Asked before every single key. The full look asks the app about all its windows and parts, too slow for quick taps. It is
// repeated when its mark is unclear or changed, when it is old, and after anything that may open something or move the focus.
// 0: nothing may go out. 2: a key may go out now. 1: all is well, but the answers took so long that the focus may have moved
// meanwhile. Then one more look must find the same mark, in a later turn of the run loop: which app is in front is only news then.
- (int)padLook {
    double began = MKNow();
    if ([_world focus] != 1) return 0;
    NSArray *mark = [_world keyMark]; // before the full look, so a change during that look shows next time
    // The focus did move while the target kept waiting keys waiting, and by none of ours: they were meant for the old place.
    if (_keys.count && (_padSlow || MKNow() - began > kMKPadSlow) && mark && _padMark && ![mark[0] isEqual:_padMark[0]] &&
        began - _padSteered > kMKPadSteer) return 0;
    BOOL known = mark && [mark isEqual:_padMark] && MKNow() - _padLooked < kMKPadLook;
    if (!known) {
        _padMark = nil;
        if (![_world keyable]) return 0;
        _padMark = mark;
        _padLooked = MKNow(); // from its end, or a slow app would be asked everything again for each key
    }
    BOOL sure = MKNow() - began <= kMKPadSlow || (known && _padSlow);
    _padSlow = !sure;
    // Last, for the same reason: lock, window and front cost the target app nothing and cannot be held up by it.
    return ![self steady] || ![_world frontmost] ? 0 : sure ? 2 : 1;
}

- (void)padTick {
    double began = MKNow();
    while (_keys.count) {
        // The modifiers cost nothing to read, so keys leave as soon as they are up. The target is watched less often until then.
        if ([_world modifiers] && MKNow() - _padWatched < kMKPadWatch) return;
        _padWatched = MKNow();
        // When the oldest key runs out of time all are dropped: a later one alone could do something else.
        int look = [self padLook];
        if (!look || MKNow() > _keys[0][1].doubleValue) break;
        if (look == 1 || [_world modifiers]) return; // the next tick looks again
        int x = _keys[0][0].intValue;
        [_keys removeObjectAtIndex:0];
        if (x > 6) _padMark = nil; // return, esc and tab open, close and move things
        if (x <= 4 || x > 6) _padSteered = MKNow(); // so do arrows, in a menu or a list
        if (![self strike:x]) break;
        if (_keys.count && MKNow() - began > kMKPadSlow) return; // a slow target: let the run loop turn between keys, see padLook
    }
    [self cancelText];
}

- (BOOL)strike:(int)x {
    CGKeyCode code = 0;
    CGEventFlags flags = 0;
    if (!MKPadKey(x, &code, &flags)) return NO;
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, code, true), up = CGEventCreateKeyboardEvent(NULL, code, false);
    BOOL ok = down && up;
    for (int i = 0; ok && i < 2; i++) {
        CGEventSetFlags(i ? up : down, flags);
        [_world post:i ? up : down];
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return ok;
}

// One Haas request, handed over once or never. 0 accepted, else the reason for lastHaasRefusal. Never raises the target.
// A cancel can only end a recording, so it needs no focus and wins over whatever waits; later actions do not drop it.
- (int)ask:(int)x {
    double began = MKNow(); // the first look at the target counts too: it can take long
    if (_haas == x || _haas == kMKPadCancel) return 7; // the waiting one still goes out, once
    BOOL cancel = x == kMKPadCancel, waiting = _typing != nil;
    [self cancelText];
    [self dropToggle];
    [self stopScroll:@"別の操作がありました"];
    if (!cancel && (waiting || _held || MKNow() - _toggled < kMKHaasGap)) return 7;
    if ([_world haasBusy]) return 7; // a cancel could overtake the toggle before it
    int problem = [self haasProblem:x];
    if (problem) return problem;
    _haas = x;
    _haasSince = began;
    _asking = [self every:0.02 run:^(MKHub *me) { [me askTick]; }];
    return 0;
}

- (int)haasProblem:(int)x {
    if ([_world blocked]) return 6;
    if (x == kMKPadCancel) return 0;
    CGRect now = CGRectZero;
    return [_world cgFrame:&now] && MKNear(now, _placed, 1) ? [_world haasTrouble] : 5;
}

- (void)askTick {
    if (!_haas) return;
    double age = MKNow() - _haasSince;
    int code = age > kMKHaasStale ? 3 : [self haasProblem:_haas];
    if (!code) {
        if (age < kMKHaasWait && [_world modifiers]) return; // the next tick looks again
        // The target may have answered late and the Mac may be locked by now. The clock is read last.
        code = [_world blocked] ? 6 : MKNow() - _haasSince > kMKHaasStale ? 3 : 0;
    }
    if (!code) {
        BOOL cancel = _haas == kMKPadCancel;
        code = [_world haas:cancel];
        if (code == 1 && !cancel) _toggled = MKNow();
    }
    [self endHaas:code];
}

- (void)dropToggle { if (_haas == kMKPadToggle) [self endHaas:3]; }

// The request was accepted, so it gets its one answer.
- (void)endHaas:(int)code {
    [_asking invalidate];
    _asking = nil;
    if (!_haas) return;
    _haas = 0;
    [self answer:code];
}

// Silent once stopped, also when the stop comes between this call and the answer. Teardown gets here from dealloc.
- (void)answer:(int)code {
    if (_state != MKLive) return;
    __weak MKHub *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MKHub *me = weak;
        void (^reply)(int) = me && me->_state == MKLive ? me.haasReply : nil;
        if (reply) reply(code);
    });
}

// Down and up carry the same point, window point, window and process, wherever the window is by then.
- (BOOL)button:(BOOL)down {
    CGPoint local = CGPointMake(_heldPoint.x - _placed.origin.x, _heldPoint.y - _placed.origin.y);
    BOOL inside = local.x >= 0 && local.y >= 0 && local.x < _placed.size.width && local.y < _placed.size.height; // NO for NAN too
    // Without its window point a click reads as (-1, height + 1) in the app. Then nothing is pressed; a release always goes out.
    if (down && (!inside || !MKSetPoint())) return NO;
    CGEventType type = _right ? (down ? kCGEventRightMouseDown : kCGEventRightMouseUp)
                              : (down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp);
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, _heldPoint, _right ? kCGMouseButtonRight : kCGMouseButtonLeft);
    if (!e) return NO;
    CGEventSetIntegerValueField(e, kCGMouseEventClickState, 1);
    CGEventSetIntegerValueField(e, kCGEventTargetUnixProcessID, _world.pid);
    MKAim(e, _heldPoint, _world.wid);
    MKSetWindowPoint(e, local);
    [_world post:e];
    CFRelease(e);
    return YES;
}

- (BOOL)press:(CGPoint)p right:(BOOL)right {
    _heldPoint = p;
    _right = right;
    if (![self button:YES]) return NO;
    _held = YES;
    _release = [self every:0.05 run:^(MKHub *me) { [me releaseButton]; }];
    return YES;
}

// A button that went down is always released, even when stopping.
- (void)releaseButton {
    [_release invalidate];
    _release = nil;
    if (!_held) return;
    _held = NO;
    [self button:NO];
}

- (BOOL)scroll:(double)delta at:(CGPoint)p flow:(BOOL)flow side:(BOOL)side {
    // The rest includes the part of a point that rounding left over, so a long train adds up.
    // Fingers stay pinned to where they began, so another point is a new gesture and takes nothing over.
    BOOL same = flow == _flow && side == _side && CGPointEqualToPoint(p, _scrollPoint);
    double rest = _scroll && same ? _total - _sent : 0, now = MKNow();
    if (_total * delta < 0) rest = 0; // reversing drops the old motion
    // A flow still moving the same way goes on from its last tick, or the next tick would only move for the time since this
    // packet and the scroll would stutter. Never from more than a frame ago, so a late tick is no jump. A flow
    // from rest starts kMKLead ago, all else now.
    BOOL on = flow && same && _scroll && _open && _total * delta > 0 && now - _began < _duration;
    BOOL first = flow && (!_scroll || (same && !_open)); // from rest: nothing of this gesture was posted yet
    if (!same) [self stopScroll:@"別の位置に移りました"]; // a gesture stays where it began
    _total = fmax(-1200, fmin(1200, rest + delta));
    _sent = 0;
    if (!on) _ticked = first ? now - kMKLead : now;
    _began = fmax(_ticked, now - kMKFrame);
    _duration = flow ? kMKFlowTime : fabs(delta) > 200 ? 0.30 : 0.18;
    _flow = flow;
    _side = side;
    _scrollPoint = p;
    if (!_scroll) _scroll = [self every:kMKFrame run:^(MKHub *me) { [me scrollTick]; }];
    if (first) {
        // One tick ahead of the timer, with the same full check. Void once this gesture has moved, stopped or been replaced.
        __weak MKHub *weak = self;
        NSTimer *mine = _scroll;
        dispatch_async(dispatch_get_main_queue(), ^{
            MKHub *me = weak;
            if (me && me->_scroll == mine && !me->_open) [me scrollTick];
        });
    }
    self.scrollStatus = flow && _open ? @"送信中" : @"送信待ち"; // no flicker within a train
    return YES;
}

// At most one event per tick, each right after a full check. The closing zero gets a tick of its own.
- (void)scrollTick {
    int focus = 0;
    NSString *problem = [self problemAt:_scrollPoint focus:&focus];
    if (problem) { [self cancelScroll:problem]; return; }
    _ticked = MKNow();
    double age = _ticked - _began, t = age / _duration;
    int want = (int)lround(_total * (_flow ? MKGlide(t) : MKEase(t))), d = want - _sent;
    if (!d && age < _duration + (_flow ? kMKFlowWait : 0)) return;
    if (![self postScroll:d phase:!d ? kCGScrollPhaseEnded : _open ? kCGScrollPhaseChanged : kCGScrollPhaseBegan]) {
        [self cancelScroll:@"イベントを作れません"];
        return;
    }
    _sent = want;
    _open = YES;
    self.scrollStatus = d ? @"送信中" : @"送信済み（動いたかは未確認）";
    if (!d) [self clearScroll];
}

- (BOOL)postScroll:(int)d phase:(CGScrollPhase)phase {
    CGEventRef e = _side ? CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, 0, d)
                         : CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, d);
    if (!e) return NO;
    CGEventSetIntegerValueField(e, kCGScrollWheelEventIsContinuous, 1);
    CGEventSetIntegerValueField(e, _side ? kCGScrollWheelEventPointDeltaAxis2 : kCGScrollWheelEventPointDeltaAxis1, d);
    CGEventSetDoubleValueField(e, _side ? kCGScrollWheelEventFixedPtDeltaAxis2 : kCGScrollWheelEventFixedPtDeltaAxis1, d / 10.0); // lines, 10 pixels each
    CGEventSetIntegerValueField(e, kCGScrollWheelEventScrollPhase, phase);
    CGEventSetIntegerValueField(e, kCGEventTargetUnixProcessID, _world.pid);
    MKAim(e, _scrollPoint, _world.wid);
    MKSetWindowPoint(e, CGPointMake(_scrollPoint.x - _placed.origin.x, _scrollPoint.y - _placed.origin.y));
    [_world post:e];
    CFRelease(e);
    return YES;
}

// Stops early. An open gesture gets its one closing zero, but only when posting is still safe.
- (void)stopScroll:(NSString *)why {
    if (!_scroll) return;
    int focus = 0;
    NSString *problem = [self problemAt:_scrollPoint focus:&focus];
    BOOL end = _open && !problem;
    [self cancelScroll:problem ?: why];
    if (end) [self postScroll:0 phase:kCGScrollPhaseEnded];
}

// Stops early and posts nothing.
- (void)cancelScroll:(NSString *)why {
    if (_scroll) self.scrollStatus = [NSString stringWithFormat:@"中断（%@）：%@", _open ? @"一部送信済み" : @"未送信", why];
    [self clearScroll];
}

- (void)clearScroll {
    [_scroll invalidate];
    _scroll = nil;
    _total = 0;
    _sent = 0;
    _open = NO;
}
@end
