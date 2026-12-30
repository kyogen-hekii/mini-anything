// Private to Link.m and test.m. The app imports Link.h only.
#import "Link.h"
#import <Carbon/Carbon.h>

enum { MKLinkKeyCount = 18, MKLinkPrefix = 16, MKLinkFlowPrefix = 17 }; // key index 0..15 = nibble, 16 = Q, 17 = C (optional)

typedef struct { int op, role, x, y; NSTimeInterval start; } MKLinkPacket;

// Pure state machine: no Carbon, no clock, no callbacks.
// One parser reads one kind of packet but is given every key: the other prefix ends whatever it had.
@interface MKLinkParser : NSObject
- (instancetype)initWithPrefix:(int)prefix; // MKLinkPrefix (same as init) or MKLinkFlowPrefix
// t = when the key was pressed, now = when it is handled. YES when a valid packet completes.
- (BOOL)press:(int)key time:(NSTimeInterval)t now:(NSTimeInterval)now packet:(MKLinkPacket *)packet;
- (void)release:(int)key;
- (void)reset;
@end

// Ten letters for a packet, nil when it is not encodable.
NSString *MKLinkEncode(int op, int role, int x, int y);
// Six letters: C, role, floor(u*16/1440), floor(v*16/1976), step, check. Grid clamped to 0..15. nil for a bad role or step.
NSString *MKLinkEncodeFlow(int role, double u, double v, int step);
// The same with 4 + role: a horizontal flow.
NSString *MKLinkEncodeSideFlow(int role, double u, double v, int step);
// Six letters: C, 8+role, a, 8+b, c, check. a = 1..6, b and c = 0..6, 0 = no key and only at the end. nil otherwise.
NSString *MKLinkEncodeBurst(int role, int a, int b, int c);
NSString *MKLinkActionName(int op); // nil for the text opcodes 10..12. 13 = padKey. Internal, never on the wire: 16..31 = flow0..flow15, 32 = padBurst, 48..63 = hflow0..hflow15
int MKLinkKeyForLetter(unichar letter); // -1 when not in the protocol

// Every system call Link makes, replaceable so tests never register a real key.
typedef struct {
    OSStatus (*install)(EventHandlerUPP handler, ItemCount count, const EventTypeSpec *types, EventHandlerRef *out);
    OSStatus (*remove)(EventHandlerRef handler);
    OSStatus (*add)(UInt32 code, UInt32 modifiers, EventHotKeyID identifier, OptionBits options, EventHotKeyRef *out);
    OSStatus (*drop)(EventHotKeyRef key);
    OSStatus (*symbolic)(CFArrayRef *out);
    EventTime (*now)(void);
} MKLinkOps;

@interface MKLink ()
- (instancetype)initWithOps:(MKLinkOps)ops;
@end
