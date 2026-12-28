// Private to Link.m and test.m. The app imports Link.h only.
#import "Link.h"
#import <Carbon/Carbon.h>

enum { MKLinkKeyCount = 17, MKLinkPrefix = 16 }; // key index 0..15 = nibble, 16 = Q

typedef struct { int op, role, x, y; NSTimeInterval start; } MKLinkPacket;

// Pure state machine: no Carbon, no clock, no callbacks.
@interface MKLinkParser : NSObject
// t = when the key was pressed, now = when it is handled. YES when a valid packet completes.
- (BOOL)press:(int)key time:(NSTimeInterval)t now:(NSTimeInterval)now packet:(MKLinkPacket *)packet;
- (void)release:(int)key;
- (void)reset;
@end

// Ten letters for a packet, nil when it is not encodable.
NSString *MKLinkEncode(int op, int role, int x, int y);
NSString *MKLinkActionName(int op); // nil for the text opcodes 10..12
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
