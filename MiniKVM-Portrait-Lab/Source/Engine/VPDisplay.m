#import "VPDisplayFallback.h"
#import "VPInternal.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>
#import <os/lock.h>
#import <stdatomic.h>

typedef NS_ENUM(NSInteger, VPDisplayError) {
    VPErrorUnavailable = 1, VPErrorCreate, VPErrorMode, VPErrorState, VPErrorWindow, VPErrorPermission, VPErrorCapture,
};

static NSError *VPMakeError(VPDisplayError code, NSString *text, NSError *under) {
    NSMutableDictionary *i = [@{NSLocalizedDescriptionKey: text} mutableCopy];
    if (under) i[NSUnderlyingErrorKey] = under;
    return [NSError errorWithDomain:@"VPDisplay" code:code userInfo:i];
}

@interface VPDisplay () <SCStreamOutput, SCStreamDelegate>
@end

@implementation VPDisplay {
    // Main thread only.
    BOOL _started, _ready, _begun, _failed, _lost, _allowOneX;
    int _stable;
    int _scale; // 2, or 1 once the allowed fallback is in use
    CFTimeInterval _t0;
    CGVirtualDisplay *_virtual;
    CGDirectDisplayID _vid;
    NSDictionary<NSNumber *, NSString *> *_before;
    NSString *_issue;
    void (^_completion)(NSScreen *, NSError *);
    void (^_onFrame)(CGImageRef);
    void (^_onError)(NSError *);
    NSWindow *_window;
    SCStream *_stream;
    dispatch_queue_t _queue;
    // Shared with the sample queue.
    atomic_bool _halted, _gotFrame, _bad;
    os_unfair_lock _lock;
    CGImageRef _pending;
    BOOL _scheduled;
    BOOL _stopped;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _queue = dispatch_queue_create("vpdisplay.frames", DISPATCH_QUEUE_SERIAL);
        _scale = 2;
    }
    return self;
}

- (BOOL)allowsOneXFallback { return _allowOneX; }
- (void)setAllowsOneXFallback:(BOOL)allow { if (!_started) _allowOneX = allow; }
- (BOOL)usingOneXFallback { return _ready && _scale == 1; }
- (NSString *)scaleLabel {
    if (!_ready) return @"仮想画面は準備中です";
    return _scale == 2 ? @"720×988（2倍 HiDPI、1440×1976画素）" : @"代替表示：1440×1976（1倍、HiDPIではありません）";
}
- (void)prepareContentView:(NSView *)view { if (self.usingOneXFallback) VPScaleView(view); }

- (void)dealloc {
    [_stream stopCaptureWithCompletionHandler:nil];
    CGImageRelease(_pending);
}

#pragma mark Virtual display

- (void)start:(void (^)(NSScreen *, NSError *))completion {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self start:completion]; }); return; }
    if (_stopped) return;
    if (_started) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion(nil, VPMakeError(VPErrorState, @"仮想画面はすでに開始されています。", nil));
        });
        return;
    }
    _started = YES;
    _completion = [completion copy];

    NSArray *missing = VPMissingAPI();
    if (missing.count) {
        [self failStart:VPErrorUnavailable text:[NSString stringWithFormat:@"このmacOSでは仮想画面を利用できません（%@）。", [missing componentsJoinedByString:@", "]]];
        return;
    }
    NSString *blocker = VPCreationBlocker();
    if (blocker) { [self failStart:VPErrorCreate text:blocker]; return; }
    _before = VPModeSnapshot();
    BOOL ok = NO;
    @autoreleasepool {
        @try { ok = [self createVirtual]; }
        @catch (NSException *e) { _issue = e.reason; }
    }
    if (!ok) {
        [self failStart:VPErrorCreate text:[NSString stringWithFormat:@"仮想画面を作成できませんでした（%@）。", _issue ?: @"不明"]];
        return;
    }
    _t0 = CACurrentMediaTime();
    [self pollReady];
}

- (BOOL)createVirtual {
    CGVirtualDisplayDescriptor *d = [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
    d.queue = dispatch_get_main_queue();
    d.name = VPDisplayName;
    d.maxPixelsWide = VPPixelsWide;
    d.maxPixelsHigh = VPPixelsHigh;
    d.sizeInMillimeters = CGSizeMake(VPMillimetersWide, VPMillimetersHigh);
    d.vendorID = VPVendorID;
    d.productID = VPProductID;
    if ([VPSerialSetter() isEqual:@"setSerialNum:"]) d.serialNum = VPSerial; else d.serialNumber = VPSerial;
    Class dc = d.class;
    if ([VPSignature(dc, @"setRedPrimary:") isEqual:@"v{CGPoint=dd}"] && [VPSignature(dc, @"setGreenPrimary:") isEqual:@"v{CGPoint=dd}"] &&
        [VPSignature(dc, @"setBluePrimary:") isEqual:@"v{CGPoint=dd}"] && [VPSignature(dc, @"setWhitePoint:") isEqual:@"v{CGPoint=dd}"]) {
        d.redPrimary = CGPointMake(0.640, 0.330);
        d.greenPrimary = CGPointMake(0.300, 0.600);
        d.bluePrimary = CGPointMake(0.150, 0.060);
        d.whitePoint = CGPointMake(0.3127, 0.3290);
    }
    __weak VPDisplay *weak = self;
    // Raw pointers: the private block's arguments are never touched, so ARC must not retain them.
    d.terminationHandler = ^(__unused void *a, __unused void *b) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak virtualLost]; });
    };

    // With hiDPI on, modes are given in points and backed by twice as many pixels. This only offers the 2x mode:
    // macOS also adds 1440x1976 at 1x and picks the default itself, so the result is always measured.
    CGVirtualDisplaySettings *s = [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
    s.hiDPI = 1;
    CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:VPPointsWide height:VPPointsHigh refreshRate:60];
    if (!mode) { _issue = @"mode"; return NO; }
    s.modes = @[mode];

    CGVirtualDisplay *v = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    if (!v) { _issue = @"initWithDescriptor"; return NO; }
    if (![v applySettings:s]) { _issue = @"applySettings"; return NO; }
    CGDirectDisplayID vid = v.displayID;
    if (vid == kCGNullDirectDisplay || _before[@(vid)]) { _issue = @"displayID"; return NO; }
    _virtual = v;
    _vid = vid;
    return YES;
}

- (NSScreen *)virtualScreen {
    for (NSScreen *s in NSScreen.screens)
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == _vid) return s;
    return nil;
}

// The matching screen once identity, mode and AppKit geometry all agree; otherwise nil and _issue is set.
- (NSScreen *)verifiedScreen {
    if (!CGDisplayIsOnline(_vid)) { _issue = @"オンラインになりません"; return nil; }
    if (!VPIsOurs(_vid)) { _issue = @"識別番号が一致しません"; return nil; }
    if (CGDisplayIsInMirrorSet(_vid)) { _issue = @"ミラーリング対象になっています"; return nil; }
    if (VPScaleOfDisplay(_vid) != _scale) { _issue = VPModeText(_vid); return nil; }
    NSScreen *s = [self virtualScreen];
    if (!s) { _issue = @"NSScreenに現れません"; return nil; }
    if (!NSEqualSizes(s.frame.size, NSMakeSize(VPPixelsWide / _scale, VPPixelsHigh / _scale)) || s.backingScaleFactor != _scale) {
        _issue = [NSString stringWithFormat:@"NSScreen %@ @%.1fx", NSStringFromSize(s.frame.size), s.backingScaleFactor];
        return nil;
    }
    return s;
}

- (void)pollReady {
    if (_stopped || !_completion) return;
    NSScreen *s = [self verifiedScreen];
    _stable = s ? _stable + 1 : 0;
    if (_stable >= 3) {
        NSString *changed = VPModeChange(_before, VPModeSnapshot());
        if (changed) {
            [self failStart:VPErrorMode text:[NSString stringWithFormat:@"実画面のモードが変化したため中止しました（%@）。", changed]];
            return;
        }
        VPLogModes(_vid);
        _ready = YES;
        void (^done)(NSScreen *, NSError *) = _completion;
        _completion = nil;
        done(s, nil);
        return;
    }
    CFTimeInterval t = CACurrentMediaTime() - _t0;
    // Settled at 1x. The mode is never switched from here: an earlier build that tried was still at 1x on 14.5,
    // and its display outlived the process (whether the switch caused that is unproven).
    if (t > 3 && !s && _scale == 2 && VPScaleOfDisplay(_vid) == 1) {
        if (!_allowOneX) {
            VPLogModes(_vid);
            [self failStart:VPErrorMode text:@"macOSが仮想画面を2倍（720×988）ではなく1倍（1440×1976）で開始したため、中止しました。"];
            return;
        }
        _scale = 1; // keep polling until the 1x screen is verified in the same way
    } else if (t > 10) {
        VPLogModes(_vid);
        [self failStart:VPErrorMode text:[NSString stringWithFormat:@"仮想画面が720×988（2倍）になりませんでした（%@）。", _issue]];
        return;
    }
    __weak VPDisplay *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [weak pollReady]; });
}

- (void)failStart:(VPDisplayError)code text:(NSString *)text {
    [self releaseVirtual];
    void (^done)(NSScreen *, NSError *) = _completion;
    _completion = nil;
    NSError *e = VPMakeError(code, text, nil);
    dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_stopped && done) done(nil, e); });
}

- (void)releaseVirtual {
    if (!_virtual) return;
    @autoreleasepool { _virtual = nil; }
    // Report only. A leftover display also blocks the next start.
    CGDirectDisplayID vid = _vid;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (CGDisplayIsOnline(vid) && VPIsLab(vid)) NSLog(@"[VPDisplay] display %u is still online 3 s after release", vid);
    });
}

- (void)virtualLost {
    if (_stopped || !_virtual) return;
    _lost = YES;
    if (_completion) [self failStart:VPErrorCreate text:@"仮想画面がmacOSによって終了されました。"];
    else if (_begun) [self failCapture:VPErrorCapture text:@"仮想画面がmacOSによって終了されました。" under:nil];
}

#pragma mark Capture of the one given window

- (void)beginCaptureOfWindow:(NSWindow *)window frame:(void (^)(CGImageRef))frame error:(void (^)(NSError *))error {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self beginCaptureOfWindow:window frame:frame error:error]; }); return; }
    if (_stopped) return;
    if (!_ready || _begun || _lost) {
        NSString *why = _lost ? @"仮想画面が失われています。" : _begun ? @"取り込みはすでに開始されています。" : @"仮想画面の準備ができていません。";
        dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_stopped) error(VPMakeError(VPErrorState, why, nil)); });
        return;
    }
    _begun = YES;
    _window = window;
    _onFrame = [frame copy];
    _onError = [error copy];
    _issue = @"応答なし";
    __weak VPDisplay *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weak firstFrameTimeout]; });
    [self findWindow];
}

- (void)firstFrameTimeout {
    if (!atomic_load(&_gotFrame))
        [self failCapture:VPErrorCapture text:[NSString stringWithFormat:@"デモ画面を取り込めませんでした（%@）。", _issue] under:nil];
}

- (void)retryFind:(NSString *)issue {
    _issue = issue;
    __weak VPDisplay *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [weak findWindow]; });
}

- (void)findWindow {
    if (_stopped || _failed) return;
    NSScreen *s = [self verifiedScreen];
    if (!s) { [self retryFind:_issue]; return; }
    if (_window.windowNumber <= 0 || !_window.visible || !NSEqualRects(_window.frame, s.frame) || _window.backingScaleFactor != _scale) {
        [self retryFind:[NSString stringWithFormat:@"ウィンドウが仮想画面全体と一致しません %@", NSStringFromRect(_window.frame)]];
        return;
    }
    __weak VPDisplay *weak = self;
    void (^got)(SCShareableContent *, NSError *) = ^(SCShareableContent *c, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak useContent:c error:e]; });
    };
    if (@available(macOS 14.4, *)) {
        // Lists this process's windows only.
        [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:got];
    } else if (CGPreflightScreenCaptureAccess()) { // never prompts
        [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES completionHandler:got];
    } else {
        [self failCapture:VPErrorPermission text:@"画面収録の許可がありません。システム設定で許可してから、もう一度開始してください。" under:nil];
    }
}

- (void)useContent:(SCShareableContent *)content error:(NSError *)err {
    if (_stopped || _failed || _stream) return;
    if (!content) {
        BOOL denied = [err.domain isEqual:SCStreamErrorDomain] && err.code == SCStreamErrorUserDeclined;
        [self failCapture:denied ? VPErrorPermission : VPErrorCapture
                     text:denied ? @"画面収録の許可がありません。" : @"取り込み対象を取得できませんでした。" under:err];
        return;
    }
    SCWindow *target = nil;
    for (SCWindow *w in content.windows)
        if (w.windowID == (CGWindowID)_window.windowNumber && w.owningApplication.processID == getpid()) target = w;
    if (!target) { [self retryFind:@"自分のウィンドウが一覧にありません"]; return; }

    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
    CGSize size = filter.contentRect.size;
    if (size.width * _scale != VPPixelsWide || size.height * _scale != VPPixelsHigh || filter.pointPixelScale != _scale) {
        [self retryFind:[NSString stringWithFormat:@"取り込みサイズ %@ @%.1fx", NSStringFromSize(size), filter.pointPixelScale]];
        return;
    }
    SCStreamConfiguration *c = [SCStreamConfiguration new];
    c.width = VPPixelsWide;
    c.height = VPPixelsHigh;
    c.minimumFrameInterval = CMTimeMake(1, 60);
    c.pixelFormat = kCVPixelFormatType_32BGRA;
    c.colorSpaceName = kCGColorSpaceSRGB;
    c.captureResolution = SCCaptureResolutionBest;
    c.scalesToFit = NO;
    c.showsCursor = NO;
    c.capturesAudio = NO;
    c.queueDepth = 4;
    c.shouldBeOpaque = YES;
    c.ignoreShadowsSingleWindow = YES;
    c.ignoreGlobalClipSingleWindow = YES;
    if (@available(macOS 14.2, *)) c.includeChildWindows = NO;

    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:c delegate:self];
    NSError *e = nil;
    if (![stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:_queue error:&e]) {
        [self failCapture:VPErrorCapture text:@"取り込みを準備できませんでした。" under:e];
        return;
    }
    _stream = stream;
    _issue = @"最初のフレームが届きません";
    __weak VPDisplay *weak = self;
    [stream startCaptureWithCompletionHandler:^(NSError *startError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            VPDisplay *me = weak;
            // Stopped while starting: the earlier stop may have been too early to count.
            if (!me || me->_stream != stream) { if (!startError) [stream stopCaptureWithCompletionHandler:nil]; return; }
            if (startError) [me failCapture:VPErrorCapture text:@"取り込みを開始できませんでした。" under:startError];
        });
    }];
}

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sb ofType:(SCStreamOutputType)type {
    (void)stream;
    if (type != SCStreamOutputTypeScreen || atomic_load(&_halted) || !CMSampleBufferIsValid(sb)) return;
    NSArray *all = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sb, false);
    NSDictionary *info = all.firstObject;
    if ([info[SCStreamFrameInfoStatus] integerValue] != SCFrameStatusComplete) return;
    CGRect r = CGRectZero;
    id dict = info[SCStreamFrameInfoContentRect];
    BOOL haveRect = [dict isKindOfClass:NSDictionary.class] && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)dict, &r);
    double scale = [info[SCStreamFrameInfoScaleFactor] doubleValue];
    CGImageRef img = haveRect && VPContentFills(r, scale) ? VPCreateImage(CMSampleBufferGetImageBuffer(sb)) : NULL;
    __weak VPDisplay *weak = self;
    if (!img) {
        // Tolerate a transient during window set-up, but not a lasting mismatch.
        if (atomic_exchange(&_bad, true)) return;
        NSString *why = [NSString stringWithFormat:@"%@ @%.1fx", NSStringFromRect(r), scale];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weak checkStillBad:why]; });
        return;
    }
    atomic_store(&_bad, false);
    os_unfair_lock_lock(&_lock);
    CGImageRef old = _pending;
    _pending = img; // newest wins
    BOOL schedule = !_scheduled;
    _scheduled = YES;
    os_unfair_lock_unlock(&_lock);
    CGImageRelease(old);
    if (schedule) dispatch_async(dispatch_get_main_queue(), ^{ [weak deliver]; });
}

- (void)checkStillBad:(NSString *)why {
    if (atomic_load(&_bad))
        [self failCapture:VPErrorCapture text:[NSString stringWithFormat:@"取り込み画像が1440×1976ではありません（%@）。", why] under:nil];
}

- (void)deliver {
    os_unfair_lock_lock(&_lock);
    CGImageRef img = _pending;
    _pending = NULL;
    _scheduled = NO;
    os_unfair_lock_unlock(&_lock);
    if (img && !_stopped && !_failed && _onFrame) {
        atomic_store(&_gotFrame, true);
        void (^cb)(CGImageRef) = _onFrame;
        cb(img);
    }
    CGImageRelease(img);
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_stream == stream) [self failCapture:VPErrorCapture text:@"取り込みが停止しました。" under:error];
    });
}

- (void)failCapture:(VPDisplayError)code text:(NSString *)text under:(NSError *)under {
    if (_stopped || _failed || !_begun) return;
    _failed = YES;
    [self endStream];
    void (^cb)(NSError *) = _onError;
    _onFrame = nil;
    _onError = nil;
    NSError *e = VPMakeError(code, text, under);
    dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_stopped && cb) cb(e); });
}

- (void)endStream {
    atomic_store(&_halted, true);
    SCStream *s = _stream;
    _stream = nil;
    _window = nil;
    if (!s) return;
    [s removeStreamOutput:self type:SCStreamOutputTypeScreen error:nil];
    [s stopCaptureWithCompletionHandler:^(__unused NSError *e) { (void)s; }]; // keeps s alive until it has stopped
}

- (void)stop {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self stop]; }); return; }
    if (_stopped) return;
    _stopped = YES;
    [self endStream];
    _completion = nil;
    _onFrame = nil;
    _onError = nil;
    os_unfair_lock_lock(&_lock);
    CGImageRef img = _pending;
    _pending = NULL;
    os_unfair_lock_unlock(&_lock);
    CGImageRelease(img);
    [self releaseVirtual];
}
@end
