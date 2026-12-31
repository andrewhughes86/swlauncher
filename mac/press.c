/* Presses one key with modifiers, as a keyboard does: press MODIFIERS KEYCODE. MODIFIERS is any of
 * c (Command), C (right Command), t (Control), o (Option), s (Shift), or -. "press click" clicks at 300,300.
 * clang -o press press.c -framework ApplicationServices */
#include <ApplicationServices/ApplicationServices.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const struct { char name; int key; CGEventFlags flags; } mods[] = {
    { 'c', 55, kCGEventFlagMaskCommand | 0x08 }, { 'C', 54, kCGEventFlagMaskCommand | 0x10 },
    { 't', 59, kCGEventFlagMaskControl | 0x01 }, { 'o', 58, kCGEventFlagMaskAlternate | 0x20 },
    { 's', 56, kCGEventFlagMaskShift | 0x02 } };

static void key( int code, int down, CGEventFlags flags )
{
    CGEventRef e = CGEventCreateKeyboardEvent( NULL, code, down );
    CGEventSetFlags( e, flags );
    CGEventPost( kCGHIDEventTap, e );
    CFRelease( e );
    usleep( 30000 );
}

int main( int argc, char **argv )
{
    CGEventFlags flags = 0, own;
    int i, code;

    if (argc == 2 && !strcmp( argv[1], "click" ))
    {
        CGPoint p = CGPointMake( 300, 300 );
        CGEventType types[] = { kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp };
        for (i = 0; i < 3; i++)
        {
            CGEventRef e = CGEventCreateMouseEvent( NULL, types[i], p, kCGMouseButtonLeft );
            CGEventPost( kCGHIDEventTap, e );
            CFRelease( e );
            usleep( 60000 );
        }
        return 0;
    }
    if (argc != 3) return 1;
    code = atoi( argv[2] );
    /* Real function, arrow and forward delete keys carry these flags. */
    own = code >= 123 && code <= 126 ? kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad :
          code >= 96 ? kCGEventFlagMaskSecondaryFn : 0;
    for (i = 0; i < 5; i++) if (strchr( argv[1], mods[i].name )) key( mods[i].key, 1, flags |= mods[i].flags );
    key( code, 1, flags | own );
    key( code, 0, flags | own );
    for (i = 4; i >= 0; i--) if (strchr( argv[1], mods[i].name )) key( mods[i].key, 0, flags &= ~mods[i].flags );
    return 0;
}
