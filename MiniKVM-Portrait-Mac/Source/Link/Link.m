// Link: decodes KVM shortcut packets (control+option+shift + Q and 16 letters, and optionally C for smooth scroll
// and pad bursts).
// Uses explicit Carbon hot keys only while started. No event tap, no key monitor, no logging.
// Main thread only. After start, actions flow once setRole: is given 1..3.
// A verified text transfer arrives as one action, "text:" + the text, with x = y = 0.
// A pad key arrives as "padKey" with the key number in x and the fixed 1446 in y.
// A C packet with 4 + role in place of the role is a horizontal flow, "hflow0".."hflow15".
// One to three quick pad keys may share a C packet. They arrive as one "padBurst", x = a<<8 | b<<4 | c, y = 1446.
#import "LinkInternal.h"
#import "../Compose/Text.h"

static const char kLetters[] = "ABDEFGILMNOPSVXZQC"; // index = nibble, then the two prefixes
static const UInt32 kCodes[MKLinkKeyCount] = {
    kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_I, kVK_ANSI_L,
    kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_S, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z,
    kVK_ANSI_Q, kVK_ANSI_C
};
static const UInt32 kModifiers = controlKey | optionKey | shiftKey;
static const UInt32 kModifierMask = cmdKey | controlKey | optionKey | shiftKey;
static const OSType kSignature = 'MKLK';
static const NSTimeInterval kMaxElapsed = 1.7 + 1e-6; // exactly 1700 ms still counts
static const NSTimeInterval kMaxFlowElapsed = 0.35 + 1e-6;
enum { kNibbles = 8, kFlowNibbles = 4, kGrid = 16, kMaxX = 1439, kMaxY = 1975, kMaxField = 4095 };
enum { kOpSwitch = 6, kOpStop = 9, kOpTextBegin = 10, kOpTextFinish = 12, kOpPad = 13, kOpFlow = 16, kOpBurst = 32, kOpSideFlow = 48 };
enum { kMaxPad = 18, kPadGuard = 0x5A6 }; // the fixed y also catches what the check misses: yLo and the check swapped
enum { kBurstFlag = 8, kMaxBurst = 6 };   // added to role and to b on the wire. Only arrows, Backspace and ForwardDelete
enum { kSideFlag = 4 };                   // added to role on the wire: the flow scrolls sideways

NSString *MKLinkActionName(int op) {
    static NSString *const names[] = {
        @"tap", @"right", @"up", @"down", @"fastUp", @"fastDown", @"rex", @"web", @"claude", @"stop"
    };
    if (op >= kOpFlow && op < kOpFlow + 16) return [NSString stringWithFormat:@"flow%d", op - kOpFlow];
    if (op >= kOpSideFlow && op < kOpSideFlow + 16) return [NSString stringWithFormat:@"hflow%d", op - kOpSideFlow];
    if (op == kOpPad) return @"padKey";
    if (op == kOpBurst) return @"padBurst";
    return op >= 0 && op <= kOpStop ? names[op] : nil;
}

int MKLinkKeyForLetter(unichar letter) {
    for (int i = 0; i < MKLinkKeyCount; i++) if (kLetters[i] == letter) return i;
    return -1;
}

// Any one changed nibble, including the check itself, is always detected.
static int Check(const int *n, int count) {
    int c = 0;
    for (int i = 0; i < count; i++) c = ((c << 1) & 15) ^ ((c & 8) ? 3 : 0) ^ n[i];
    return c;
}

static BOOL ValidFields(int op, int role, int x, int y) {
    if (op < 0 || op > kOpPad || role < 1 || role > 3 || x < 0 || y < 0) return NO;
    if (op == kOpPad) return x >= 1 && x <= kMaxPad && y == kPadGuard;
    if (op >= kOpTextBegin) return x <= kMaxField && y <= kMaxField; // MKText validates the payload
    if (x > kMaxX || y > kMaxY) return NO;
    return op < kOpSwitch || (x == 0 && y == 0);
}

NSString *MKLinkEncode(int op, int role, int x, int y) {
    if (!ValidFields(op, role, x, y)) return nil;
    int n[kNibbles] = { op, role, x >> 8, (x >> 4) & 15, x & 15, y >> 8, (y >> 4) & 15, y & 15 };
    char s[kNibbles + 3] = { 'Q' };
    for (int i = 0; i < kNibbles; i++) s[i + 1] = kLetters[n[i]];
    s[kNibbles + 1] = kLetters[Check(n, kNibbles)];
    return @(s);
}

static int GridCell(double value, int size) { return (int)fmin(kGrid - 1, fmax(0, floor(value * kGrid / size))); }
static int CellCenter(int cell, int size) { return (2 * cell + 1) * size / (2 * kGrid); }

static NSString *ShortPacket(const int *n) {
    char s[kFlowNibbles + 3] = { 'C' };
    for (int i = 0; i < kFlowNibbles; i++) s[i + 1] = kLetters[n[i]];
    s[kFlowNibbles + 1] = kLetters[Check(n, kFlowNibbles)];
    return @(s);
}

NSString *MKLinkEncodeFlow(int role, double u, double v, int step) {
    if (role < 1 || role > 3 || step < 0 || step > 15) return nil;
    return ShortPacket((int[]){ role, GridCell(u, kMaxX + 1), GridCell(v, kMaxY + 1), step });
}

NSString *MKLinkEncodeSideFlow(int role, double u, double v, int step) {
    if (role < 1 || role > 3 || step < 0 || step > 15) return nil;
    return ShortPacket((int[]){ kSideFlag + role, GridCell(u, kMaxX + 1), GridCell(v, kMaxY + 1), step });
}

// b and c may be 0 = no key, but only at the end: no key follows a missing one.
static BOOL ValidBurst(int role, int a, int b, int c) {
    return role >= 1 && role <= 3 && a >= 1 && a <= kMaxBurst && b >= 0 && b <= kMaxBurst
        && c >= 0 && c <= kMaxBurst && (b || !c);
}

NSString *MKLinkEncodeBurst(int role, int a, int b, int c) {
    if (!ValidBurst(role, a, b, c)) return nil;
    return ShortPacket((int[]){ kBurstFlag + role, a, kBurstFlag + b, c });
}

@implementation MKLinkParser {
    int _prefix, _nibbles;
    NSTimeInterval _limit;
    int _digits[kNibbles + 1];  // sized for the longer packet
    int _count;                 // -1 idle, else nibbles received
    uint32_t _held;             // keys down since the last prefix, filters auto repeat
    NSTimeInterval _start, _last;
}
- (instancetype)init { return [self initWithPrefix:MKLinkPrefix]; }
- (instancetype)initWithPrefix:(int)prefix {
    if ((self = [super init])) {
        BOOL flow = prefix == MKLinkFlowPrefix;
        _prefix = prefix;
        _nibbles = flow ? kFlowNibbles : kNibbles;
        _limit = flow ? kMaxFlowElapsed : kMaxElapsed;
        _count = -1;
    }
    return self;
}
- (void)reset {
    _count = -1;
    memset(_digits, 0, sizeof _digits); // may hold part of a text symbol
}
- (void)release:(int)key {
    if (key >= 0 && key < MKLinkPrefix) _held &= ~(1u << key);
}
- (BOOL)press:(int)key time:(NSTimeInterval)t now:(NSTimeInterval)now packet:(MKLinkPacket *)packet {
    if (key == _prefix) {
        // Packets are sent serially, so a new prefix also recovers from any lost key up.
        _count = 0; _held = 0; _start = _last = t;
        if (!(now >= t && now - t <= _limit)) _count = -1;
        return NO;
    }
    if (key >= MKLinkPrefix) { [self reset]; return NO; } // the other prefix: what follows is not ours
    if (key < 0 || _count < 0) return NO;
    if (!(t >= _last && now >= t && now - _start <= _limit)) { _count = -1; return NO; }
    if (_held & (1u << key)) return NO;
    _held |= 1u << key;
    _last = t;
    _digits[_count++] = key;
    if (_count <= _nibbles) return NO;
    _count = -1;
    const int *d = _digits;
    if (d[_nibbles] != Check(d, _nibbles)) return NO;
    MKLinkPacket p;
    if (_prefix == MKLinkFlowPrefix && d[0] >= kBurstFlag) { // never a scroll, whatever else is wrong with it
        int role = d[0] - kBurstFlag, a = d[1], b = d[2] - kBurstFlag, c = d[3];
        if (!ValidBurst(role, a, b, c)) return NO;
        p = (MKLinkPacket){ kOpBurst, role, a << 8 | b << 4 | c, kPadGuard, _start };
    } else if (_prefix == MKLinkFlowPrefix) {
        BOOL side = d[0] > kSideFlag;
        p =(MKLinkPacket){ (side ? kOpSideFlow : kOpFlow) + d[3], d[0] - (side ? kSideFlag : 0), CellCenter(d[1], kMaxX + 1), CellCenter(d[2], kMaxY + 1), _start };
        if (p.role < 1 || p.role > 3) return NO;
    } else {
        p = (MKLinkPacket){ d[0], d[1], d[2] << 8 | d[3] << 4 | d[4], d[5] << 8 | d[6] << 4 | d[7], _start };
        if (!ValidFields(p.op, p.role, p.x, p.y)) return NO;
    }
    if (packet) *packet = p;
    return YES;
}
@end

static OSStatus RealInstall(EventHandlerUPP h, ItemCount n, const EventTypeSpec *types, EventHandlerRef *out) {
    return InstallEventHandler(GetEventDispatcherTarget(), h, n, types, NULL, out);
}
static OSStatus RealAdd(UInt32 code, UInt32 mods, EventHotKeyID ident, OptionBits options, EventHotKeyRef *out) {
    return RegisterEventHotKey(code, mods, ident, GetEventDispatcherTarget(), options, out);
}

// The handler finds its link here instead of through userData, so it can never see a freed object.
static __weak MKLink *gActive;
static UInt32 gSession;

@interface MKLink ()
- (void)key:(int)key down:(BOOL)down time:(NSTimeInterval)t;
- (BOOL)ownsSession:(UInt32)session;
@end

static OSStatus OnHotKey(EventHandlerCallRef next, EventRef event, void *context) {
    (void)next; (void)context;
    EventHotKeyID ident = { 0, 0 };
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
                                        sizeof ident, NULL, &ident);
    if (status != noErr || ident.signature != kSignature) return eventNotHandledErr;
    MKLink *link = gActive;
    if (![link ownsSession:ident.id >> 8]) return noErr; // late event from a stopped session
    [link key:(int)(ident.id & 255) down:GetEventKind(event) == kEventHotKeyPressed time:GetEventTime(event)];
    return noErr;
}

@implementation MKLink {
    MKLinkOps _ops;
    MKLinkParser *_parser, *_flow;
    MKText *_text;
    void (^_handler)(NSString *, int, int);
    EventHandlerRef _eventHandler;
    EventHotKeyRef _keys[MKLinkKeyCount];
    UInt32 _session;
    int _role;
    NSTimeInterval _roleTime;
}

- (instancetype)init {
    return [self initWithOps:(MKLinkOps){ RealInstall, RemoveEventHandler, RealAdd, UnregisterEventHotKey,
                                          CopySymbolicHotKeys, GetCurrentEventTime }];
}
- (instancetype)initWithOps:(MKLinkOps)ops {
    if ((self = [super init])) {
        _ops = ops;
        _parser = [MKLinkParser new];
        _flow = [[MKLinkParser alloc] initWithPrefix:MKLinkFlowPrefix];
        _text = [MKText new];
    }
    return self;
}
- (void)dealloc { [self resetInput]; [self teardown]; }

- (void)resetInput { [_parser reset]; [_flow reset]; [_text reset]; }

- (void)teardown {
    for (int i = 0; i < MKLinkKeyCount; i++) {
        if (_keys[i]) _ops.drop(_keys[i]);
        _keys[i] = NULL;
    }
    if (_eventHandler) _ops.remove(_eventHandler);
    _eventHandler = NULL;
}

// System shortcuts do not make RegisterEventHotKey fail, so check them separately.
// One bit per key index that an enabled system shortcut already uses. Unknown means all of them.
- (uint32_t)takenKeys {
    CFArrayRef raw = NULL;
    if (_ops.symbolic(&raw) != noErr || !raw) return ~0u;
    uint32_t taken = 0;
    for (NSDictionary *item in CFBridgingRelease(raw)) {
        if (![item[(__bridge id)kHISymbolicHotKeyEnabled] boolValue]) continue;
        NSNumber *code = item[(__bridge id)kHISymbolicHotKeyCode];
        UInt32 mods = [item[(__bridge id)kHISymbolicHotKeyModifiers] unsignedIntValue];
        if (!code || (mods & kModifierMask) != kModifiers) continue;
        for (int i = 0; i < MKLinkKeyCount; i++) if (code.unsignedIntValue == kCodes[i]) taken |= 1u << i;
    }
    return taken;
}

- (BOOL)start:(void (^)(NSString *, int, int))handler {
    if (!NSThread.isMainThread || !handler || _handler || gActive) return NO;
    uint32_t taken = [self takenKeys];
    if (taken & ~(1u << MKLinkFlowPrefix)) return NO; // only C is optional
    const EventTypeSpec types[] = {
        { kEventClassKeyboard, kEventHotKeyPressed }, { kEventClassKeyboard, kEventHotKeyReleased }
    };
    BOOL ok = _ops.install(OnHotKey, 2, types, &_eventHandler) == noErr && _eventHandler;
    gSession = (gSession + 1) & 0xFFFFFF;
    _session = gSession;
    for (int i = 0; ok && i < MKLinkKeyCount; i++) {
        if (taken >> i & 1) continue;
        EventHotKeyID ident = { kSignature, _session << 8 | (UInt32)i };
        BOOL added = _ops.add(kCodes[i], kModifiers, ident, kEventHotKeyExclusive, &_keys[i]) == noErr && _keys[i];
        if (i != MKLinkFlowPrefix) ok = added;
        else if (!added) _keys[i] = NULL; // everything else works without it
    }
    if (!ok) { [self teardown]; return NO; }
    [self resetInput];
    _downCount = _packetCount = 0;
    _roleTime = _ops.now();
    _handler = [handler copy];
    gActive = self;
    return YES;
}

- (BOOL)flowAvailable { return _keys[MKLinkFlowPrefix] != NULL; }

- (void)setRole:(int)role {
    _role = role >= 1 && role <= 3 ? role : 0;
    _roleTime = _ops.now();
    [self resetInput];
}

- (void)stop {
    if (gActive == self) gActive = nil;
    _handler = nil;
    _role = 0;
    _downCount = _packetCount = 0;
    [self resetInput];
    [self teardown];
}

- (BOOL)ownsSession:(UInt32)session { return _handler && session == _session; }

- (void)key:(int)key down:(BOOL)down time:(NSTimeInterval)t {
    if (!down) { [_parser release:key]; [_flow release:key]; return; }
    _downCount++;
    if (key == MKLinkFlowPrefix) [_text reset]; // a C packet ends a partial text, even if it never completes
    MKLinkPacket p = { 0 };
    NSTimeInterval now = _ops.now();
    // Both see every key. At most one is inside a packet, because each prefix ends the other's.
    BOOL done = [_parser press:key time:MIN(t, now) now:now packet:&p];
    if ([_flow press:key time:MIN(t, now) now:now packet:&p]) done = YES;
    if (!done) return;
    _packetCount++;
    BOOL accepted = _role ? p.role == _role : p.op == kOpStop;
    if (p.op != kOpStop && p.start < _roleTime) accepted = NO; // aimed at the screen before this role was ready
    NSString *action = nil;
    if (accepted && p.op >= kOpTextBegin && p.op <= kOpTextFinish) {
        NSString *text = [_text take:p.op x:p.x y:p.y role:p.role time:now]; // nil until complete and verified
        if (text) action = [@"text:" stringByAppendingString:text];
        p.x = p.y = 0;
    } else {
        [_text reset]; // anything else, even when refused, ends a partial text
        if (accepted) action = MKLinkActionName(p.op);
    }
    void (^handler)(NSString *, int, int) = _handler;
    if (handler && action) handler(action, p.x, p.y); // may stop or release self: touch nothing after this
}
@end
