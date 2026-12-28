// Engine-private: local declarations of the undocumented CGVirtualDisplay API plus pure helpers.
// Classes are only ever reached through NSClassFromString, so nothing here creates a link dependency.
#import <Cocoa/Cocoa.h>
#import <CoreVideo/CoreVideo.h>
#import <IOKit/graphics/IOGraphicsTypes.h>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"

enum {
    VPPointsWide = 720, VPPointsHigh = 988, VPPixelsWide = 1440, VPPixelsHigh = 1976,
    // Serial 0x00010001 came up at 1x on 14.5. A new serial gives a new display UUID, so macOS cannot
    // reapply a 1x choice it may have remembered for the old one.
    VPVendorID = 0x5650, VPProductID = 0x4C31, VPSerial = 0x00010002,
    // Nominal size only; a virtual display has no real one. 139x190 mm (264 ppi) came up at 1x while macOS
    // reported DisplayDPICutoff = 300 for it. 112x154 mm is 326 ppi. That this yields a 2x default is
    // inferred from that key and NOT yet verified; the engine measures the resulting scale either way.
    VPMillimetersWide = 112, VPMillimetersHigh = 154,
};
static NSString *const VPDisplayName = @"MiniKVM Portrait Lab";

@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum, serialNumber;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@property(nonatomic, copy) id terminationHandler;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@end

// "return type + argument types" of an instance method, or nil when it does not exist.
static NSString *VPSignature(Class cls, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (!cls || ![cls instancesRespondToSelector:s]) return nil;
    NSMethodSignature *m = [cls instanceMethodSignatureForSelector:s];
    NSMutableString *out = [NSMutableString stringWithUTF8String:m.methodReturnType];
    for (NSUInteger i = 2; i < m.numberOfArguments; i++) [out appendFormat:@"%s", [m getArgumentTypeAtIndex:i]];
    return out;
}

static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *VPRequiredAPI(void) {
    return @{
        @"CGVirtualDisplayDescriptor": @{
            @"setQueue:": @"v@", @"setName:": @"v@", @"setMaxPixelsWide:": @"vI", @"setMaxPixelsHigh:": @"vI",
            @"setSizeInMillimeters:": @"v{CGSize=dd}", @"setVendorID:": @"vI", @"setProductID:": @"vI",
            @"setTerminationHandler:": @"v@?" },
        @"CGVirtualDisplayMode": @{ @"initWithWidth:height:refreshRate:": @"@IId" },
        @"CGVirtualDisplaySettings": @{ @"setHiDPI:": @"vI", @"setModes:": @"v@" },
        @"CGVirtualDisplay": @{ @"initWithDescriptor:": @"@@", @"applySettings:": @"B@", @"displayID": @"I" },
    };
}

// The serial setter has been seen under two names; either one is enough.
static NSString *VPSerialSetter(void) {
    Class d = NSClassFromString(@"CGVirtualDisplayDescriptor");
    for (NSString *s in @[@"setSerialNum:", @"setSerialNumber:"])
        if ([VPSignature(d, s) isEqual:@"vI"]) return s;
    return nil;
}

// Empty when every class, selector and type encoding matches the declarations above.
static NSArray<NSString *> *VPMissingAPI(void) {
    NSMutableArray *bad = [NSMutableArray array];
    NSDictionary *api = VPRequiredAPI();
    for (NSString *name in api) {
        Class cls = NSClassFromString(name);
        if (!cls) { [bad addObject:name]; continue; }
        for (NSString *sel in api[name]) {
            NSString *have = VPSignature(cls, sel);
            if (![have isEqual:api[name][sel]])
                [bad addObject:[NSString stringWithFormat:@"-[%@ %@] %@≠%@", name, sel, have ?: @"none", api[name][sel]]];
        }
    }
    if (!VPSerialSetter()) [bad addObject:@"CGVirtualDisplayDescriptor serial setter"];
    return bad;
}

static NSArray<NSNumber *> *VPOnlineDisplays(void) {
    CGDirectDisplayID ids[32]; uint32_t n = 0;
    NSMutableArray *a = [NSMutableArray array];
    if (CGGetOnlineDisplayList(32, ids, &n) == kCGErrorSuccess)
        for (uint32_t i = 0; i < n; i++) [a addObject:@(ids[i])];
    return a;
}

static BOOL VPIsOurs(CGDirectDisplayID d) {
    return CGDisplayVendorNumber(d) == VPVendorID && CGDisplayModelNumber(d) == VPProductID && CGDisplaySerialNumber(d) == VPSerial;
}

// Any lab display, whichever build or serial made it.
static BOOL VPIsLab(CGDirectDisplayID d) {
    if (CGDisplayVendorNumber(d) == VPVendorID && CGDisplayModelNumber(d) == VPProductID) return YES;
    for (NSScreen *s in NSScreen.screens)
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == d && [s.localizedName hasPrefix:VPDisplayName]) return YES;
    return NO;
}

// Why a virtual display must not be created now, or nil. Fails closed when the display list is unreadable.
static NSString *VPCreationBlocker(void) {
    NSArray<NSNumber *> *all = VPOnlineDisplays();
    if (!all.count) return @"画面の一覧を確認できないため、仮想画面を作成しません。";
    for (NSNumber *d in all)
        if (VPIsLab(d.unsignedIntValue))
            return [NSString stringWithFormat:@"以前の仮想画面（ID %@）が残っているため、新しく作成しません。使用中のアプリを終了し、それでも残る場合は作業を保存してログアウトしてください。", d];
    return nil;
}

// 2 = 720x988 pt on 1440x1976 px, 1 = 1440x1976 pt on 1440x1976 px, 0 = anything else.
static int VPScaleForSizes(size_t w, size_t h, size_t pw, size_t ph) {
    if (pw != VPPixelsWide || ph != VPPixelsHigh) return 0;
    if (w == VPPointsWide && h == VPPointsHigh) return 2;
    return w == pw && h == ph ? 1 : 0;
}

static int VPScaleOfDisplay(CGDirectDisplayID d) {
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(d);
    if (!m) return 0;
    int s = VPScaleForSizes(CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m));
    CGDisplayModeRelease(m);
    return s;
}

// 1x fallback: lay the view out in 720x988 units over 1440x1976 real pixels.
static void VPScaleView(NSView *view) { [view setBoundsSize:NSMakeSize(VPPointsWide, VPPointsHigh)]; }

static NSString *VPModeText(CGDirectDisplayID d) {
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(d);
    if (!m) return @"no mode";
    NSString *s = [NSString stringWithFormat:@"%zux%zu pt / %zux%zu px @%.2f rot%.0f mirror%u",
        CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m),
        CGDisplayModeGetRefreshRate(m), CGDisplayRotation(d), CGDisplayMirrorsDisplay(d)];
    CGDisplayModeRelease(m);
    return s;
}

// Every mode macOS offers for a display, HiDPI duplicates included. Read-only.
static NSArray *VPAllModes(CGDirectDisplayID d) {
    return CFBridgingRelease(CGDisplayCopyAllDisplayModes(d, (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES})) ?: @[];
}

static double VPModeScale(CGDisplayModeRef m) {
    return m && CGDisplayModeGetWidth(m) ? (double)CGDisplayModeGetPixelWidth(m) / CGDisplayModeGetWidth(m) : 0;
}

static NSString *VPModeLine(CGDisplayModeRef m) {
    uint32_t f = CGDisplayModeGetIOFlags(m);
    return [NSString stringWithFormat:@"id=%d %zux%zu pt / %zux%zu px @%.2f scale%.2g flags=0x%x%s%s%s", CGDisplayModeGetIODisplayModeID(m),
        CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m),
        CGDisplayModeGetRefreshRate(m), VPModeScale(m), f, f & kDisplayModeNativeFlag ? " native" : "", f & kDisplayModeDefaultFlag ? " default" : "",
        CGDisplayModeIsUsableForDesktopGUI(m) ? "" : " not-for-GUI"];
}

static NSDictionary<NSNumber *, NSString *> *VPModeSnapshot(void) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    for (NSNumber *d in VPOnlineDisplays()) r[d] = VPModeText(d.unsignedIntValue);
    return r;
}

// Displays present in both snapshots whose mode differs (hot-plugging is not our doing).
static NSString *VPModeChange(NSDictionary<NSNumber *, NSString *> *before, NSDictionary<NSNumber *, NSString *> *now) {
    for (NSNumber *d in before)
        if (now[d] && ![now[d] isEqual:before[d]])
            return [NSString stringWithFormat:@"display %@: %@ → %@", d, before[d], now[d]];
    return nil;
}

static BOOL VPModeIsExact(CGDisplayModeRef m) {
    return m && VPScaleForSizes(CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m)) == 2;
}

// Logs what macOS actually gave our display, next to what was asked for. Read-only.
static void VPLogModes(CGDirectDisplayID d) {
    NSLog(@"[VPDisplay] display %u: requested 720x988 pt / 1440x1976 px (HiDPI), got %@, detected scale %d", d, VPModeText(d), VPScaleOfDisplay(d));
    for (id m in VPAllModes(d)) NSLog(@"[VPDisplay]   %@", VPModeLine((__bridge CGDisplayModeRef)m));
}

// True when the captured content covers the whole 1440x1976 surface (rect in points or already in pixels).
static BOOL VPContentFills(CGRect r, double scale) {
    if (fabs(r.origin.x) > 0.5 || fabs(r.origin.y) > 0.5) return NO;
    for (int i = 0; i < 2; i++) {
        double k = i ? 1 : scale;
        if (fabs(r.size.width * k - VPPixelsWide) <= 1 && fabs(r.size.height * k - VPPixelsHigh) <= 1) return YES;
    }
    return NO;
}

// Copies a 1440x1976 BGRA buffer so SCK gets its surface back at once. No colour conversion, no resampling.
static CGImageRef VPCreateImage(CVPixelBufferRef pb) CF_RETURNS_RETAINED {
    if (!pb || CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA ||
        CVPixelBufferGetWidth(pb) != VPPixelsWide || CVPixelBufferGetHeight(pb) != VPPixelsHigh ||
        CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    CGImageRef img = NULL;
    size_t row = CVPixelBufferGetBytesPerRow(pb);
    const UInt8 *base = CVPixelBufferGetBaseAddress(pb);
    CFDataRef data = base ? CFDataCreate(NULL, base, (CFIndex)(row * VPPixelsHigh)) : NULL;
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    if (data) {
        CGDataProviderRef p = CGDataProviderCreateWithCFData(data);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        img = CGImageCreate(VPPixelsWide, VPPixelsHigh, 8, 32, row, cs,
            (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, p, NULL, false, kCGRenderingIntentDefault);
        CGColorSpaceRelease(cs); CGDataProviderRelease(p); CFRelease(data);
    }
    return img;
}
#pragma clang diagnostic pop
