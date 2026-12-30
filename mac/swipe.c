/* Sends one trackpad swipe to the window at 250,250: 600 pixels of fingers, then 800 of glide.
 * clang -o swipe swipe.c -framework ApplicationServices */
#include <ApplicationServices/ApplicationServices.h>
#include <unistd.h>

static void step( int pixels, int phase, int momentum )
{
    CGEventRef e = CGEventCreateScrollWheelEvent( NULL, kCGScrollEventUnitPixel, 1, pixels );
    CGEventSetLocation( e, CGPointMake( 250, 250 ) );
    CGEventSetIntegerValueField( e, kCGScrollWheelEventIsContinuous, 1 );
    CGEventSetIntegerValueField( e, kCGScrollWheelEventScrollPhase, phase );
    CGEventSetIntegerValueField( e, kCGScrollWheelEventMomentumPhase, momentum );
    CGEventPost( kCGHIDEventTap, e );
    CFRelease( e );
    usleep( 12000 );
}

int main( void )
{
    int i;
    CGWarpMouseCursorPosition( CGPointMake( 250, 250 ) );
    usleep( 300000 );
    for (i = 0; i < 20; i++) step( 30, i ? kCGScrollPhaseChanged : kCGScrollPhaseBegan, 0 );
    step( 0, kCGScrollPhaseEnded, 0 );
    for (i = 0; i < 40; i++) step( 20, 0, i ? kCGMomentumScrollPhaseContinue : kCGMomentumScrollPhaseBegin );
    step( 0, 0, kCGMomentumScrollPhaseEnd );
    return 0;
}
