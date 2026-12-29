// Fabricated packets against stubbed Carbon calls. Registers no real key and posts no event.
#import "LinkInternal.h"

static int gChecks, gFailures;
#define CHECK(cond, ...) do { gChecks++; if (!(cond)) { gFailures++; \
    printf("FAIL line %d: %s  %s\n", __LINE__, #cond, [NSString stringWithFormat:@"" __VA_ARGS__].UTF8String); } } while (0)

// Stub system
static EventHandlerUPP sHandler;
static int sHandlers, sLive, sAdds, sFailAt, sBadDrop;
static BOOL sInstallFails, sSymbolicFails;
static NSArray *sSymbolic;
static double sNow;
static BOOL sKeyLive[1000];
static UInt32 sCodes[1000], sMods[1000], sIds[1000];
static OptionBits sOptions[1000];

static OSStatus StubInstall(EventHandlerUPP h, ItemCount n, const EventTypeSpec *t, EventHandlerRef *out) {
    (void)t;
    if (sInstallFails || n != 2) return paramErr;
    sHandler = h; sHandlers++; *out = (EventHandlerRef)(uintptr_t)0x10;
    return noErr;
}
static OSStatus StubRemove(EventHandlerRef h) { (void)h; sHandlers--; return noErr; }
static OSStatus StubAdd(UInt32 code, UInt32 mods, EventHotKeyID ident, OptionBits o, EventHotKeyRef *out) {
    if (sAdds == sFailAt) return eventHotKeyExistsErr;
    sCodes[sAdds] = code; sMods[sAdds] = mods; sIds[sAdds] = ident.id; sOptions[sAdds] = o;
    sKeyLive[sAdds] = YES; sLive++;
    *out = (EventHotKeyRef)(uintptr_t)(++sAdds);
    return noErr;
}
static OSStatus StubDrop(EventHotKeyRef k) {
    uintptr_t i = (uintptr_t)k - 1;
    if (i >= 1000 || !sKeyLive[i]) { sBadDrop++; return paramErr; }
    sKeyLive[i] = NO; sLive--;
    return noErr;
}
static OSStatus StubSymbolic(CFArrayRef *out) {
    if (sSymbolicFails) return paramErr;
    *out = CFBridgingRetain([sSymbolic copy]);
    return noErr;
}
static EventTime StubNow(void) { return sNow; }

static MKLink *NewLink(void) {
    sAdds = sLive = sHandlers = 0; sFailAt = -1; sInstallFails = sSymbolicFails = NO; sSymbolic = @[];
    memset(sKeyLive, 0, sizeof sKeyLive);
    sNow += 10;
    return [[MKLink alloc] initWithOps:(MKLinkOps){ StubInstall, StubRemove, StubAdd, StubDrop, StubSymbolic, StubNow }];
}

// Build an event object and hand it straight to the captured handler; it never enters any queue.
static void Send(UInt32 kind, int key, UInt32 base, double when) {
    EventRef e = NULL;
    EventHotKeyID ident = { 'MKLK', base + (UInt32)key };
    CreateEvent(NULL, kEventClassKeyboard, kind, when, kEventAttributeNone, &e);
    SetEventParameter(e, kEventParamDirectObject, typeEventHotKeyID, sizeof ident, &ident);
    sHandler(NULL, e, NULL);
    ReleaseEvent(e);
}
static UInt32 Base(void) { return sIds[sAdds - 1] & ~255u; }
static void TypeWithStep(NSString *keys, double step) {
    UInt32 base = Base();
    for (NSUInteger i = 0; i < keys.length; i++) {
        int key = MKLinkKeyForLetter([keys characterAtIndex:i]);
        if (i) sNow += step;
        Send(kEventHotKeyPressed, key, base, sNow);
        Send(kEventHotKeyReleased, key, base, sNow);
    }
}
static void Type(NSString *keys) { TypeWithStep(keys, 0.02); }

static NSMutableArray<NSString *> *gGot;
static void (^Record)(NSString *, int, int) = ^(NSString *a, int x, int y) {
    CHECK(NSThread.isMainThread);
    [gGot addObject:[NSString stringWithFormat:@"%@ %d %d", a, x, y]];
};
static NSString *Take(void) {
    NSString *s = [gGot componentsJoinedByString:@"|"];
    [gGot removeAllObjects];
    return s;
}
static NSString *const kTap = @"QABAAAAAAS";
static NSString *const kAlphabet = @"ABDEFGILMNOPSVXZQ";

// The check written another way: the sum over GF(16) (x^4 = x + 1) of nibble i times x^(7-i).
static int ReferenceCheck(const int *n) {
    static const int power[8] = { 11, 12, 6, 3, 8, 4, 2, 1 };
    int sum = 0;
    for (int i = 0; i < 8; i++) {
        int product = 0;
        for (int b = 0; b < 4; b++) if (n[i] >> b & 1) product ^= power[i] << b;
        for (int b = 6; b >= 4; b--) if (product >> b & 1) product ^= 0x13 << (b - 4);
        sum ^= product;
    }
    return sum;
}
static BOOL CheckIsRight(NSString *keys) {
    int n[9];
    for (int i = 0; i < 9; i++) n[i] = MKLinkKeyForLetter([keys characterAtIndex:(NSUInteger)i + 1]);
    return ReferenceCheck(n) == n[8];
}
// Every keys string that differs from this one in exactly one place, including a stray or missing Q.
static void EachSingleChange(NSString *keys, void (^body)(NSString *changed)) {
    for (NSUInteger i = 0; i < keys.length; i++) for (NSUInteger k = 0; k < kAlphabet.length; k++) {
        if ([keys characterAtIndex:i] == [kAlphabet characterAtIndex:k]) continue;
        body([keys stringByReplacingCharactersInRange:NSMakeRange(i, 1)
                                           withString:[kAlphabet substringWithRange:NSMakeRange(k, 1)]]);
    }
}

static void TestVectors(NSString *path) {
    NSDictionary *v = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:nil];
    CHECK([v[@"valid"] count] == 14 && [v[@"reject"] count] == 15 && [v[@"acceptDuringTransition"] count] == 2);
    CHECK([v[@"text"] count] == 1);
    int gaps = 0;
    MKLink *link = NewLink();
    CHECK([link start:Record]);
    for (NSDictionary *d in v[@"valid"]) {
        int op = [d[@"op"] intValue], role = [d[@"role"] intValue], x = [d[@"x"] intValue], y = [d[@"y"] intValue];
        NSString *keys = d[@"keys"], *want = [NSString stringWithFormat:@"%@ %d %d", d[@"action"], x, y], *got;
        CHECK([MKLinkEncode(op, role, x, y) isEqual:keys], @"%@", keys);
        [link setRole:role];
        Type(keys);
        got = Take();
        CHECK([got isEqual:want], @"%@ gave %@", keys, got);
        CHECK(CheckIsRight(keys), @"%@", keys);
        EachSingleChange(keys, ^(NSString *changed) {
            Type(changed);
            NSString *bad = Take(); CHECK(bad.length == 0, @"%@ changed to %@ gave %@", keys, changed, bad);
        });
        [link setRole:role]; // the last change ends in Q, which rightly starts a new packet
        // Any one lost key, or any two neighbours swapped, must do nothing.
        for (NSUInteger i = 0; i < keys.length; i++) {
            Type([keys stringByReplacingCharactersInRange:NSMakeRange(i, 1) withString:@""]);
            got = Take(); CHECK(got.length == 0, @"%@ drop %lu gave %@", keys, i, got);
            if (i + 1 == keys.length) continue;
            NSString *a = [keys substringWithRange:NSMakeRange(i, 1)], *b = [keys substringWithRange:NSMakeRange(i + 1, 1)];
            if ([a isEqual:b]) continue;
            Type([keys stringByReplacingCharactersInRange:NSMakeRange(i, 2) withString:[b stringByAppendingString:a]]);
            got = Take();
            if (i + 2 == keys.length && op < 6) {
                // Known limit of the specified check: with no step after yLo, swapping yLo and the check always
                // passes. Pinned exactly: same action and x, only the low nibble of y differs.
                int y2 = (y & ~15) | MKLinkKeyForLetter([b characterAtIndex:0]);
                NSString *shifted = [NSString stringWithFormat:@"%@ %d %d", d[@"action"], x, y2];
                CHECK([got isEqual:shifted], @"%@ gave %@", keys, got);
                gaps++;
                continue;
            }
            CHECK(got.length == 0, @"%@ swap %lu gave %@", keys, i, got);
        }
    }
    printf("Known limit: yLo and check swapped is accepted for %d of %lu vectors (y off by < 16)\n",
           gaps, [v[@"valid"] count]);
    for (NSDictionary *d in v[@"reject"]) {
        NSString *keys = d[@"keys"];
        // Everything but the checksum case must be refused for its own reason, not for a bad check.
        if (keys.length == 10) CHECK(CheckIsRight(keys) == ![d[@"why"] hasPrefix:@"checksum"], @"%@", d[@"why"]);
        [link setRole:[d[@"shownRole"] intValue]];
        Type(keys);
        NSString *got = Take();
        CHECK(got.length == 0, @"%@ gave %@", d[@"why"], got);
    }
    for (NSDictionary *d in v[@"text"]) {
        [link setRole:[d[@"role"] intValue]];
        for (NSString *keys in d[@"packets"]) { CHECK(CheckIsRight(keys) && gGot.count == 0, @"%@", keys); Type(keys); }
        NSString *got = Take(), *want = [NSString stringWithFormat:@"text:%@ 0 0", d[@"text"]];
        CHECK([got isEqual:want], @"%@ gave %@", want, got);
    }
    for (NSDictionary *d in v[@"acceptDuringTransition"]) {
        [link setRole:[d[@"shownRole"] intValue]];
        Type(d[@"keys"]);
        CHECK([Take() isEqual:@"stop 0 0"]);
    }
    [link stop];
}

static void TestRoundTrip(void) {
    MKLink *link = NewLink();
    [link start:Record];
    for (int op = 0; op <= 9; op++) for (int role = 1; role <= 3; role++) {
        [link setRole:role];
        for (int x = 0; x <= 1439; x += op < 6 ? 131 : 9999) for (int y = 0; y <= 1975; y += op < 6 ? 179 : 9999) {
            Type(MKLinkEncode(op, role, x, y));
            NSString *want = [NSString stringWithFormat:@"%@ %d %d", MKLinkActionName(op), x, y];
            CHECK([Take() isEqual:want], @"%@", want);
        }
    }
    CHECK(!MKLinkEncode(0, 1, 1440, 0) && !MKLinkEncode(0, 1, 0, 1976) && !MKLinkEncode(0, 0, 0, 0));
    CHECK(!MKLinkEncode(0, 4, 0, 0) && !MKLinkEncode(-1, 1, 0, 0) && !MKLinkEncode(9, 1, 1, 0) && !MKLinkEncode(0, 1, -1, 0));
    CHECK(!MKLinkEncode(13, 1, 0, 0) && !MKLinkEncode(14, 1, 0, 0) && !MKLinkEncode(15, 1, 0, 0));
    CHECK(!MKLinkEncode(10, 1, 4096, 0) && !MKLinkEncode(11, 1, 0, 4096) && !MKLinkEncode(12, 0, 0, 0) && !MKLinkEncode(11, 1, 0, -1));
    [link stop];
}

// Parser alone, all 13 opcodes and 3 roles: the packet is read back, and no single changed key gets through.
static int Feed(MKLinkParser *parser, const int *keys, MKLinkPacket *packet) {
    static double t = 0;
    int hits = 0;
    for (int i = 0; i < 10; i++) {
        t += 0.01;
        hits += [parser press:keys[i] time:t now:t packet:packet];
        [parser release:keys[i]];
    }
    return hits;
}
static void TestEveryChange(void) {
    MKLinkParser *parser = [MKLinkParser new];
    long packets = 0, changes = 0;
    for (int op = 0; op <= 12; op++) for (int role = 1; role <= 3; role++) {
        BOOL text = op >= 10, point = op < 6;
        int maxX = text ? 4095 : point ? 1439 : 0, maxY = text ? 4095 : point ? 1975 : 0;
        for (int x = 0; x <= maxX; x += text ? 273 : 131) for (int y = 0; y <= maxY; y += text ? 273 : 179) {
            int keys[10] = { MKLinkPrefix, op, role, x >> 8, x >> 4 & 15, x & 15, y >> 8, y >> 4 & 15, y & 15 };
            keys[9] = ReferenceCheck(keys + 1);
            MKLinkPacket p = { -1, -1, -1, -1, 0 };
            CHECK(Feed(parser, keys, &p) == 1 && p.op == op && p.role == role && p.x == x && p.y == y,
                  @"op %d role %d %d %d", op, role, x, y);
            CHECK(MKLinkKeyForLetter([MKLinkEncode(op, role, x, y) characterAtIndex:9]) == keys[9]);
            packets++;
            for (int i = 0; i < 10; i++) for (int k = 0; k <= MKLinkPrefix; k++) {
                int old = keys[i];
                if (k == old) continue;
                keys[i] = k;
                CHECK(Feed(parser, keys, NULL) == 0, @"op %d role %d %d %d key %d changed to %d", op, role, x, y, i, k);
                keys[i] = old;
                changes++;
            }
        }
    }
    printf("Single changes: %ld packets, %ld changed copies\n", packets, changes);
}

// Text transfers. Synthetic strings only.
static NSArray<NSNumber *> *Scalars(NSString *s) {
    NSData *d = [s dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    const uint32_t *c = d.bytes;
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < d.length / 4; i++) [out addObject:@(c[i])];
    return out;
}
static NSString *TextPacket(int op, int role, uint32_t value) {
    return MKLinkEncode(op, role, (int)(value >> 12), (int)(value & 4095));
}
static NSArray<NSString *> *FrameWith(NSArray<NSNumber *> *scalars, int role, uint32_t beginXor, uint32_t finishXor) {
    uint32_t check = 0;
    NSMutableArray *out = [NSMutableArray array];
    for (NSNumber *c in scalars) {
        check = (check * 31 + c.unsignedIntValue) & 65535;
        [out addObject:TextPacket(11, role, c.unsignedIntValue)];
    }
    uint32_t header = (uint32_t)scalars.count << 16 | check;
    [out insertObject:TextPacket(10, role, header ^ beginXor) atIndex:0];
    [out addObject:TextPacket(12, role, header ^ finishXor)];
    return out;
}
static NSArray<NSString *> *Frame(NSString *s, int role) { return FrameWith(Scalars(s), role, 0, 0); }
static NSString *Deliver(NSArray<NSString *> *packets, double gap) {
    for (NSString *keys in packets) { Type(keys); sNow += gap; }
    return Take();
}
static NSString *Arrives(NSString *s) { return [NSString stringWithFormat:@"text:%@ 0 0", s]; }

static void TestText(void) {
    MKLink *link = NewLink();
    [link start:Record];
    NSString *full = [@"" stringByPaddingToLength:96 withString:@"漢字かなABC、" startingAtIndex:0];
    NSString *over = [full stringByAppendingString:@"A"], *got;
    CHECK(Scalars(full).count == 96);
    for (int role = 1; role <= 3; role++) for (NSString *s in @[ @"A", @" ", @"text:", @"こんにちは。", @"𠮷野家😀é", full ]) {
        [link setRole:role];
        NSArray *f = Frame(s, role);
        for (NSUInteger i = 0; i + 1 < f.count; i++) { Type(f[i]); CHECK(gGot.count == 0, @"nothing before the finish"); }
        Type(f.lastObject);
        got = Take(); CHECK([got isEqual:Arrives(s)], @"%@ gave %@", s, got);
        Type(f.lastObject); CHECK(Take().length == 0, @"finish twice");
        CHECK(Deliver([f subarrayWithRange:NSMakeRange(1, f.count - 1)], 0.02).length == 0, @"no begin");
    }
    [link setRole:1];
    CHECK(Deliver(Frame(over, 1), 0.02).length == 0 && Deliver(Frame(@"", 1), 0.02).length == 0, @"97 and 0 symbols");
    CHECK(Deliver(FrameWith(Scalars(@"かな"), 1, 1, 1), 0.02).length == 0, @"wrong check16 at both ends");
    CHECK(Deliver(FrameWith(Scalars(@"かな"), 1, 0, 1), 0.02).length == 0, @"finish differs in check16");
    CHECK(Deliver(FrameWith(Scalars(@"かな"), 1, 0, 1 << 16), 0.02).length == 0, @"finish differs in count");
    for (NSNumber *bad in @[ @0, @9, @10, @13, @0x1B, @0x7F, @0x85, @0x2028, @0x2029, @0xD800, @0xDFFF, @0x110000, @0xFFFFFF ]) {
        got = Deliver(FrameWith(@[ @'A', bad, @'B' ], 1, 0, 0), 0.02);
        CHECK(got.length == 0, @"scalar %@", bad);
    }
    CHECK([Deliver(Frame(@"かな", 1), 0.02) isEqual:Arrives(@"かな")], @"works after refusals");

    // Damage anywhere in a transfer: nothing arrives.
    NSArray<NSString *> *f = Frame(@"あ𠮷A", 1);
    __block long damaged = 0;
    for (NSUInteger i = 0; i < f.count; i++) {
        NSMutableArray *m;
        EachSingleChange(f[i], ^(NSString *changed) {
            NSMutableArray *c = [f mutableCopy]; c[i] = changed;
            [link setRole:1];
            NSString *bad = Deliver(c, 0.02);
            CHECK(bad.length == 0, @"packet %lu as %@ gave %@", i, changed, bad);
            damaged++;
        });
        m = [f mutableCopy]; [m removeObjectAtIndex:i];
        [link setRole:1]; CHECK(Deliver(m, 0.02).length == 0, @"packet %lu lost", i);
        if (i > 0 && i + 1 < f.count) {
            m = [f mutableCopy]; [m insertObject:f[i] atIndex:i];
            [link setRole:1]; CHECK(Deliver(m, 0.02).length == 0, @"symbol %lu twice", i);
        }
        if (i + 1 < f.count) {
            m = [f mutableCopy]; [m exchangeObjectAtIndex:i withObjectAtIndex:i + 1];
            [link setRole:1]; CHECK(Deliver(m, 0.02).length == 0, @"packets %lu and next swapped", i);
        }
        // yLo and check swapped passes the packet check (known limit) but not check16.
        NSString *k = f[i];
        m = [f mutableCopy];
        m[i] = [[k substringToIndex:8] stringByAppendingFormat:@"%@%@", [k substringFromIndex:9], [k substringWithRange:NSMakeRange(8, 1)]];
        [link setRole:1]; CHECK([m[i] isEqual:k] || Deliver(m, 0.02).length == 0, @"packet %lu end swapped", i);
    }
    printf("Text: %ld damaged transfers\n", damaged);

    // Anything else in the middle ends the transfer, even when it is itself refused.
    for (NSUInteger at = 1; at < f.count; at++) for (int what = 0; what < 16; what++) {
        [link setRole:1];
        CHECK(Deliver([f subarrayWithRange:NSMakeRange(0, at)], 0.02).length == 0);
        NSString *want = @"";
        if (what <= 9) { // every ordinary operation
            int x = what < 6 ? 5 : 0, y = what < 6 ? 6 : 0;
            Type(MKLinkEncode(what, 1, x, y));
            want = [NSString stringWithFormat:@"%@ %d %d", MKLinkActionName(what), x, y];
        } else if (what == 10) Type(MKLinkEncode(0, 2, 5, 6));
        else if (what == 11) Type(MKLinkEncode(9, 2, 0, 0));
        else if (what == 12) Type(TextPacket(11, 2, 'A'));
        else if (what == 13) [link setRole:1];
        else if (what == 14) { [link setRole:0]; [link setRole:1]; }
        else { [link stop]; CHECK([link start:Record]); [link setRole:1]; }
        got = Deliver([f subarrayWithRange:NSMakeRange(at, f.count - at)], 0.02);
        CHECK([got isEqual:want], @"interruption %d at %lu gave %@", what, at, got);
    }
    [link setRole:2]; CHECK(Deliver(f, 0.02).length == 0, @"other role");
    [link setRole:0]; CHECK(Deliver(f, 0.02).length == 0, @"during a transition");

    // A packet takes 0.18 s, so completions are gap + 0.18 s apart. Limits: 2.5 s idle, 70 s overall.
    [link setRole:1];
    CHECK([Deliver(f, 2.31) isEqual:Arrives(@"あ𠮷A")], @"2.49 s apart");
    CHECK(Deliver(f, 2.33).length == 0, @"2.51 s apart");
    NSString *a35 = [@"" stringByPaddingToLength:35 withString:@"かな" startingAtIndex:0];
    CHECK([Deliver(Frame(a35, 1), 1.75) isEqual:Arrives(a35)], @"69.5 s overall");
    CHECK(Deliver(Frame([a35 stringByAppendingString:@"あ"], 1), 1.75).length == 0, @"71.4 s overall");
    CHECK([Deliver(f, 0.02) isEqual:Arrives(@"あ𠮷A")]);
    [link stop];

    // The handler may stop or release the link from a text action too.
    link = NewLink();
    __weak MKLink *weakLink = link;
    [link start:^(NSString *a, int x, int y) { Record(a, x, y); [weakLink stop]; }];
    [link setRole:1];
    CHECK([Deliver([f arrayByAddingObjectsFromArray:f], 0.02) isEqual:Arrives(@"あ𠮷A")] && sLive == 0 && sHandlers == 0);
    __block MKLink *owned;
    __weak MKLink *gone;
    @autoreleasepool {
        gone = owned = NewLink();
        [owned start:^(NSString *a, int x, int y) { Record(a, x, y); owned = nil; }];
        [owned setRole:1];
        for (NSString *keys in f) Type(keys);
    }
    CHECK(!gone && sLive == 0 && sHandlers == 0 && [Take() isEqual:Arrives(@"あ𠮷A")], @"released inside a text action");
}

static void TestKeysAndRepeats(void) {
    MKLink *link = NewLink();
    [link start:Record];
    [link setRole:1];
    UInt32 base = Base();
    // Every key repeats three times before its key up: still one action.
    for (NSUInteger i = 0; i < kTap.length; i++) {
        int key = MKLinkKeyForLetter([kTap characterAtIndex:i]);
        for (int n = 0; n < 3; n++) { sNow += 0.01; Send(kEventHotKeyPressed, key, base, sNow); }
        Send(kEventHotKeyReleased, key, base, sNow);
    }
    CHECK([Take() isEqual:@"tap 0 0"]);
    // Lost key up: that packet dies, the next one works.
    Send(kEventHotKeyPressed, 16, base, sNow); Send(kEventHotKeyPressed, 0, base, sNow);
    Send(kEventHotKeyPressed, 1, base, sNow);  Send(kEventHotKeyPressed, 0, base, sNow);
    Type(@"AAAAAAS"); CHECK(Take().length == 0);
    Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]);
    Type(@"QABAAQABAAAAAAS"); CHECK([Take() isEqual:@"tap 0 0"], @"Q restarts");
    Type(@"QABAAAAAASABAAAAAAS"); CHECK([Take() isEqual:@"tap 0 0"], @"letters after a packet are ignored");
    Type(@"QABAAAAAAE"); Type(@"S"); CHECK(Take().length == 0, @"no retry after a bad checksum");
    [link stop];
}

static void TestTiming(void) {
    MKLink *link = NewLink();
    [link start:Record];
    [link setRole:1];
    TypeWithStep(kTap, 1.7 / 9); CHECK([Take() isEqual:@"tap 0 0"], @"1700 ms");
    TypeWithStep(kTap, 1.701 / 9); CHECK(Take().length == 0, @"1701 ms");
    UInt32 base = Base();
    // Typed quickly but handled late because the main thread was busy.
    double typed = sNow + 0.1;
    sNow += 3;
    for (NSUInteger i = 0; i < kTap.length; i++) {
        int key = MKLinkKeyForLetter([kTap characterAtIndex:i]);
        Send(kEventHotKeyPressed, key, base, typed + 0.01 * i); Send(kEventHotKeyReleased, key, base, typed + 0.01 * i);
    }
    CHECK(Take().length == 0, @"stale queue");
    Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]);
    [link stop];
}

static void TestRoles(void) {
    MKLink *link = NewLink();
    [link start:Record];
    Type(kTap); CHECK(Take().length == 0, @"role starts at 0");
    [link setRole:1];
    Type(@"QABAA"); [link setRole:1]; Type(@"AAAAS"); CHECK(Take().length == 0, @"role change resets the parser");
    Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]);
    [link setRole:4]; Type(kTap); CHECK(Take().length == 0, @"unknown role is 0");
    // Packets typed before the role became ready: tap is dropped, stop still works.
    for (NSString *keys in @[ kTap, @"QNBAAAAAAA" ]) {
        double typed = sNow; sNow += 0.5;
        [link setRole:1];
        for (NSUInteger i = 0; i < keys.length; i++) {
            int key = MKLinkKeyForLetter([keys characterAtIndex:i]);
            Send(kEventHotKeyPressed, key, Base(), typed + 0.01 * i); Send(kEventHotKeyReleased, key, Base(), typed + 0.01 * i);
        }
        CHECK([Take() isEqual:keys == kTap ? @"" : @"stop 0 0"]);
    }
    [link stop];
}

static void TestRegistration(void) {
    MKLink *link = NewLink();
    CHECK(sAdds == 0, @"nothing registered before start");
    CHECK(![link start:(id)nil] && sAdds == 0);
    CHECK([link start:Record] && sLive == 17 && sHandlers == 1);
    NSMutableSet *codes = [NSMutableSet set];
    for (int i = 0; i < sAdds; i++) {
        [codes addObject:@(sCodes[i])];
        CHECK(sMods[i] == (controlKey | optionKey | shiftKey) && sOptions[i] == kEventHotKeyExclusive);
    }
    NSSet *want = [NSSet setWithArray:@[ @0, @11, @2, @14, @3, @5, @34, @37, @46, @45, @31, @35, @1, @9, @7, @6, @12 ]];
    CHECK([codes isEqual:want]);
    CHECK(![link start:Record] && sLive == 17, @"second start changes nothing");
    MKLink *other = [[MKLink alloc] initWithOps:(MKLinkOps){ StubInstall, StubRemove, StubAdd, StubDrop, StubSymbolic, StubNow }];
    CHECK(![other start:Record] && sLive == 17, @"one link at a time");
    [other stop];
    [link setRole:1]; Type(kTap); CHECK([Take() isEqual:@"tap 0 0"], @"unaffected by the other link");
    [link stop]; [link stop];
    CHECK(sLive == 0 && sHandlers == 0 && sBadDrop == 0);

    for (int i = 0; i < 17; i++) { // any single conflict rolls everything back, and a later start works
        link = NewLink(); sFailAt = i;
        CHECK(![link start:Record] && sAdds == i && sLive == 0 && sHandlers == 0, @"conflict at %d", i);
        sFailAt = -1;
        CHECK([link start:Record] && sLive == 17);
        [link stop];
    }
    link = NewLink(); sInstallFails = YES;
    CHECK(![link start:Record] && sAdds == 0 && sHandlers == 0);
    link = NewLink(); sSymbolicFails = YES;
    CHECK(![link start:Record] && sAdds == 0 && sHandlers == 0);

    NSDictionary *(^shortcut)(int, int, BOOL) = ^(int code, int mods, BOOL on) {
        return @{ (__bridge id)kHISymbolicHotKeyCode: @(code), (__bridge id)kHISymbolicHotKeyModifiers: @(mods),
                  (__bridge id)kHISymbolicHotKeyEnabled: @(on) };
    };
    int ours = controlKey | optionKey | shiftKey;
    link = NewLink(); sSymbolic = @[ shortcut(kVK_ANSI_Q, ours, YES) ];
    CHECK(![link start:Record] && sAdds == 0, @"system shortcut conflict");
    link = NewLink();
    sSymbolic = @[ shortcut(kVK_ANSI_Q, ours, NO), shortcut(kVK_ANSI_Q, cmdKey, YES), shortcut(kVK_ANSI_J, ours, YES) ];
    CHECK([link start:Record], @"unrelated system shortcuts");
    [link stop];

    link = NewLink();
    __block BOOL started = YES;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ started = [link start:Record]; dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    CHECK(!started && sAdds == 0, @"main thread only");
}

static void TestTeardown(void) {
    MKLink *link = NewLink();
    [link start:Record]; [link setRole:1];
    UInt32 old = Base();
    Type(@"QABAAAAAA");
    [link stop];
    Send(kEventHotKeyPressed, MKLinkKeyForLetter('S'), old, sNow); CHECK(Take().length == 0, @"late event after stop");
    CHECK([link start:Record]);
    [link setRole:1];
    for (NSUInteger i = 0; i < kTap.length; i++) {
        int key = MKLinkKeyForLetter([kTap characterAtIndex:i]);
        Send(kEventHotKeyPressed, key, old, sNow); Send(kEventHotKeyReleased, key, old, sNow);
    }
    CHECK(Take().length == 0, @"events of the old session");
    Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]);
    [link stop];
    CHECK([link start:Record]); Type(kTap); CHECK(Take().length == 0, @"stop clears the role");
    [link stop];
    CHECK(sLive == 0 && sHandlers == 0);

    // The handler stops the link.
    link = NewLink();
    __weak MKLink *weakLink = link;
    [link start:^(NSString *a, int x, int y) { Record(a, x, y); [weakLink stop]; }];
    [link setRole:1];
    Type([kTap stringByAppendingString:kTap]);
    CHECK([Take() isEqual:@"tap 0 0"] && sLive == 0 && sHandlers == 0, @"stop inside the handler");

    // The handler drops the last reference.
    __block MKLink *owned;
    __weak MKLink *gone;
    @autoreleasepool {
        gone = owned = NewLink();
        [owned start:^(NSString *a, int x, int y) { Record(a, x, y); owned = nil; }];
        [owned setRole:1];
        Type(@"QNBAAAAAAA");
    }
    CHECK(!gone, @"released inside the handler");
    CHECK(sLive == 0 && sHandlers == 0, @"live %d handlers %d", sLive, sHandlers);
    Type(kTap);
    NSString *got = Take();
    CHECK([got isEqual:@"stop 0 0"], @"gave %@", got);

    // The handler changes role, then goes on.
    link = NewLink();
    weakLink = link;
    [link start:^(NSString *a, int x, int y) { Record(a, x, y); [weakLink setRole:0]; [weakLink setRole:2]; }];
    [link setRole:1];
    Type(@"QLBAAAAAAM"); Type(kTap); Type(@"QADDVAEVSO");
    CHECK([Take() isEqual:@"web 0 0|tap 720 988"]);
    [link stop];

    @autoreleasepool { MKLink *forgotten = NewLink(); CHECK([forgotten start:Record] && sLive == 17); forgotten = nil; }
    CHECK(sLive == 0 && sHandlers == 0 && sBadDrop == 0, @"dealloc unregisters");
}

// Session counters: every key down, and packets the parser accepted whatever the role.
#define COUNTS(l, d, p) CHECK((l).downCount == (d) && (l).packetCount == (p), @"%lu %lu", (l).downCount, (l).packetCount)
static void TestCounters(void) {
    MKLink *link = NewLink();
    COUNTS(link, 0, 0);
    [link start:Record];
    COUNTS(link, 0, 0);
    Type(kTap); CHECK(Take().length == 0); COUNTS(link, 10, 1); // valid, though role 0 refuses it
    [link setRole:1]; COUNTS(link, 10, 1);                      // a role change is the same session
    Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]); COUNTS(link, 20, 2);
    Type(@"QABAAAAAAE"); COUNTS(link, 30, 2);                   // bad checksum
    Type(@"S"); COUNTS(link, 31, 2);                            // stray letter
    UInt32 base = Base();
    for (int n = 0; n < 3; n++) Send(kEventHotKeyPressed, MKLinkPrefix, base, sNow);
    Send(kEventHotKeyReleased, MKLinkPrefix, base, sNow); COUNTS(link, 34, 2); // Q alone counts, key up does not
    NSArray *f = Frame(@"かな", 1);
    CHECK([Deliver(f, 0.02) isEqual:Arrives(@"かな")]); COUNTS(link, 34 + 10 * f.count, 2 + f.count);
    CHECK(![link start:Record]); COUNTS(link, 34 + 10 * f.count, 2 + f.count); // refused start changes nothing
    [link stop]; COUNTS(link, 0, 0);
    Send(kEventHotKeyPressed, 0, base, sNow); COUNTS(link, 0, 0);
    sFailAt = sAdds; CHECK(![link start:Record]); COUNTS(link, 0, 0); sFailAt = -1;
    CHECK([link start:Record]); COUNTS(link, 0, 0);
    Send(kEventHotKeyPressed, 0, base, sNow); COUNTS(link, 0, 0); // late event of the old session
    Type(kTap); COUNTS(link, 10, 1);
    [link stop]; COUNTS(link, 0, 0);

    __weak MKLink *weakLink = link;
    [link start:^(NSString *a, int x, int y) { Record(a, x, y); COUNTS(weakLink, 10, 1); [weakLink stop]; }];
    [link setRole:1]; Type(kTap); CHECK([Take() isEqual:@"tap 0 0"]); COUNTS(link, 0, 0); // stopped by its own handler
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        gGot = [NSMutableArray array];
        sNow = 1000;
        TestVectors(@(argv[1]));
        TestRoundTrip();
        TestEveryChange();
        TestText();
        TestKeysAndRepeats();
        TestTiming();
        TestRoles();
        TestRegistration();
        TestTeardown();
        TestCounters();
        printf("Link: %d checks, %d failures\n", gChecks, gFailures);
    }
    return gFailures ? 1 : 0;
}
