#define __STDC_WANT_LIB_EXT1__ 1
#import "Text.h"
#include <math.h>
#include <string.h>

enum { kBegin = 10, kSymbol = 11, kFinish = 12, kMaxSymbols = 96 };
static const double kIdle = 2.5 + 1e-6, kTotal = 70 + 1e-6; // the exact limits still count

static BOOL ValidScalar(uint32_t c) {
    if (c < 0x20 || (c >= 0x7F && c <= 0x9F)) return NO;   // C0, delete, C1
    if (c == 0x2028 || c == 0x2029) return NO;             // Unicode line breaks
    return c <= 0x10FFFF && !(c >= 0xD800 && c <= 0xDFFF);
}

@implementation MKText {
    uint32_t _symbols[kMaxSymbols];
    uint32_t _header;   // count << 16 | check16, 0 while idle
    uint32_t _count;
    int _role;
    double _start, _last;
}

- (void)reset {
    memset_s(_symbols, sizeof _symbols, 0, sizeof _symbols);
    _header = _count = 0;
    _role = 0;
    _start = _last = 0;
}

- (NSString *)take:(int)op x:(int)x y:(int)y role:(int)role time:(double)t {
    BOOL ok = isfinite(t) && role >= 1 && role <= 3 && x >= 0 && x <= 4095 && y >= 0 && y <= 4095;
    uint32_t value = ok ? (uint32_t)x << 12 | (uint32_t)y : 0;

    if (ok && op == kBegin) { // always starts over, so a retry never mixes with an abandoned transfer
        [self reset];
        uint32_t want = value >> 16;
        if (want < 1 || want > kMaxSymbols) return nil;
        _header = value;
        _role = role;
        _start = _last = t;
        return nil;
    }

    uint32_t want = _header >> 16;
    ok = ok && want && role == _role && t >= _last && t - _last <= kIdle && t - _start <= kTotal;
    if (ok && op == kSymbol && _count < want && ValidScalar(value)) {
        _symbols[_count++] = value;
        _last = t;
        return nil;
    }

    NSString *text = nil;
    if (ok && op == kFinish && value == _header && _count == want) {
        unichar units[kMaxSymbols * 2];
        NSUInteger length = 0;
        uint32_t check = 0;
        for (uint32_t i = 0; i < want; i++) {
            uint32_t c = _symbols[i];
            check = (check * 31 + c) & 65535;
            if (c > 0xFFFF) {
                units[length++] = (unichar)(0xD800 + ((c - 0x10000) >> 10));
                units[length++] = (unichar)(0xDC00 + ((c - 0x10000) & 0x3FF));
            } else units[length++] = (unichar)c;
        }
        if (check == (value & 65535)) text = [NSString stringWithCharacters:units length:length];
        memset_s(units, sizeof units, 0, sizeof units);
    }
    [self reset];
    return text;
}
@end
