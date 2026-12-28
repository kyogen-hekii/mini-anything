// Offline decoder tests on synthetic packets, including the vectors produced by text.js.
#import "Text.h"
#include <math.h>

static int gChecks;
#define CHECK(c) do { gChecks++; if (!(c)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #c); exit(1); } } while (0)

typedef struct { int op, x, y; } Packet;
static Packet P(int op, uint32_t v) { return (Packet){ op, (int)(v >> 12), (int)(v & 4095) }; }
static NSString *Take(MKText *t, Packet p, int role, double time) { return [t take:p.op x:p.x y:p.y role:role time:time]; }

static int Encode(const uint32_t *c, int n, Packet *out) {
    uint32_t h = 0;
    for (int i = 0; i < n; i++) { h = (h * 31 + c[i]) & 65535; out[i + 1] = P(11, c[i]); }
    out[0] = P(10, (uint32_t)n << 16 | h); out[n + 1] = P(12, (uint32_t)n << 16 | h);
    return n + 2;
}
// Everything before the last packet must return nil.
static NSString *Run(MKText *t, const Packet *p, int n, double start, double step) {
    NSString *s = nil;
    for (int i = 0; i < n; i++) { CHECK(!s); s = Take(t, p[i], 2, start + i * step); }
    return s;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        MKText *t = [MKText new];
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSArray *vectors = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        CHECK(vectors.count > 10);
        for (NSDictionary *v in vectors) {
            Packet p[98]; int n = 0;
            for (NSArray *q in v[@"packets"]) p[n++] = (Packet){ [q[0] intValue], [q[1] intValue], [q[2] intValue] };
            NSArray *units = v[@"units"]; // numbers, because NSJSONSerialization drops a leading U+FEFF
            NSString *got = Run(t, p, n, 10, .5);
            CHECK(got.length == units.count);
            for (NSUInteger i = 0; i < units.count; i++) CHECK([got characterAtIndex:i] == [units[i] intValue]);
            CHECK(!Take(t, p[n - 1], 2, 60)); // a repeated finish delivers nothing
        }

        const uint32_t c[] = { 0x97F3, 0x58F0, 0x1F363, 0x5165, 0x529B }; // 音声🍣入力
        NSString *text = @"音声🍣入力";
        Packet p[8]; int n = Encode(c, 5, p);
        for (int k = 0; k < n; k++) { // drop one, then double one
            Packet q[8]; int m = 0;
            for (int i = 0; i < n; i++) if (i != k) q[m++] = p[i];
            CHECK(!Run(t, q, m, 0, .1)); [t reset];
            m = 0;
            for (int i = 0; i < n; i++) { q[m++] = p[i]; if (i == k) q[m++] = p[i]; }
            NSString *last = nil, *any = nil;
            for (int i = 0; i < m; i++) { last = Take(t, q[i], 2, i * .1); if (last) any = last; }
            CHECK(k == 0 ? [last isEqual:text] : k == n - 1 ? [any isEqual:text] && !last : !any);
            [t reset];
        }
        for (int k = 1; k < n - 2; k++) { // reordered or altered symbols
            Packet q[8]; memcpy(q, p, sizeof q);
            q[k] = p[k + 1]; q[k + 1] = p[k]; CHECK(!Run(t, q, n, 0, .1)); [t reset];
            q[k] = p[k]; q[k + 1] = p[k + 1]; q[k].y ^= 1; CHECK(!Run(t, q, n, 0, .1)); [t reset];
        }

        // Interruptions: other op, reserved 13, other role, bad fields, clock faults, reset. A retry then works.
        const Packet clash[] = { {0,5,5}, {1,0,0}, {5,0,0}, {6,0,0}, {9,0,0}, {13,0,0}, {-1,0,0}, {11,-1,0}, {11,4096,0},
                                 {11,0,-1}, {11,3,4096}, {12,0,0}, P(12, 5u << 16) };
        for (size_t k = 0; k < sizeof clash / sizeof *clash + 7; k++) {
            CHECK(!Run(t, p, 3, 5, .1));
            size_t e = k - sizeof clash / sizeof *clash;
            if (k < sizeof clash / sizeof *clash) CHECK(!Take(t, clash[k], 2, 5.3));
            else if (e == 0) CHECK(!Take(t, p[3], 1, 5.3));
            else if (e == 1) CHECK(!Take(t, p[3], 0, 5.3));
            else if (e == 2) CHECK(!Take(t, p[3], 4, 5.3));
            else if (e == 3) CHECK(!Take(t, p[3], 2, 5.1));
            else if (e == 4) CHECK(!Take(t, p[3], 2, NAN));
            else if (e == 5) CHECK(!Take(t, p[3], 2, INFINITY));
            else [t reset];
            for (int i = 3; i < n; i++) CHECK(!Take(t, p[i], 2, 5.4 + i * .1));
            CHECK([Run(t, p, n, 7, .1) isEqual:text]);
        }
        CHECK(!Run(t, p, 4, 0, .1)); // abandoned transfer, then a fresh begin
        CHECK([Run(t, p, n, .5, .1) isEqual:text]);

        // Timing
        CHECK([Run(t, p, n, 100, 2.5) isEqual:text]);
        CHECK(!Run(t, p, n, 100, 2.501));
        uint32_t many[96]; Packet big[98];
        for (int i = 0; i < 96; i++) many[i] = 0x3042 + (uint32_t)i % 80;
        int bn = Encode(many, 96, big);
        CHECK(Run(t, big, bn, 0, 70.0 / 97).length == 96);
        CHECK(!Run(t, big, bn, 0, 70.1 / 97));

        // Forbidden symbols with an otherwise correct count and check, then bad counts
        const uint32_t bad[] = { 0, 9, 10, 13, 27, 31, 127, 0x85, 0x9F, 0x2028, 0x2029, 0xD800, 0xDBFF, 0xDC00, 0xDFFF, 0x110000, 0xFFFFFF };
        for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
            const uint32_t one[] = { 0x3042, bad[i] };
            Packet q[4]; CHECK(!Run(t, q, Encode(one, 2, q), 0, .1));
        }
        const uint32_t good[] = { 32, 126, 0xA0, 0xD7FF, 0xE000, 0x10FFFF };
        for (size_t i = 0; i < sizeof good / sizeof *good; i++) { Packet q[3]; CHECK(Run(t, q, Encode(good + i, 1, q), 0, .1)); }
        CHECK(!Take(t, P(10, 0), 2, 0) && !Take(t, P(12, 0), 2, .1));
        uint32_t over[97]; Packet ob[99];
        for (int i = 0; i < 97; i++) over[i] = 0x3042;
        CHECK(!Run(t, ob, Encode(over, 97, ob), 0, .1));

        // The decoder must not keep the delivered string alive.
        __weak NSString *weak = nil;
        @autoreleasepool { NSString *s = Run(t, big, bn, 0, .1); weak = s; CHECK(weak.length == 96); }
        CHECK(!weak);

        // Noise never crashes and never yields control characters.
        srandom(7);
        NSCharacterSet *control = [NSCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
        double now = 0;
        for (int i = 0; i < 200000; i++) @autoreleasepool {
            Packet q = random() % 3 ? p[random() % n] : (Packet){ (int)(random() % 16) - 1, (int)(random() % 4200) - 50, (int)(random() % 4200) - 50 };
            NSString *s = Take(t, q, random() % 50 ? 2 : (int)(random() % 5), now += (random() % 100) / 100.0);
            if (s) CHECK([s rangeOfCharacterFromSet:control].location == NSNotFound);
        }
        printf("MKText: %d checks passed, %lu vectors\n", gChecks, (unsigned long)vectors.count);
    }
    return 0;
}
