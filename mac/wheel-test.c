/* Prints what a Windows program gets from each swipe that swipe.c sends: the number of wheel
 * messages, their sum, and how many were not whole clicks. Stops after argv[1] swipes. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static int count, sum, odd;
static DWORD last;

static LRESULT CALLBACK proc( HWND w, UINT m, WPARAM a, LPARAM b )
{
    if (m == WM_MOUSEWHEEL)
    {
        int delta = (short)HIWORD( a );
        count++;
        sum += delta;
        if (delta % 120) odd++;
        last = GetTickCount();
        return 0;
    }
    return DefWindowProcW( w, m, a, b );
}

int main( int argc, char **argv )
{
    WNDCLASSW c = { .lpfnWndProc = proc, .lpszClassName = L"wheel", .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1) };
    int left = argc > 1 ? atoi( argv[1] ) : 1;
    DWORD start = GetTickCount();
    MSG m;

    RegisterClassW( &c );
    CreateWindowExW( WS_EX_TOPMOST, L"wheel", L"wheel test", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 600, 400, 0, 0, 0, 0 );
    while (left && GetTickCount() - start < 60000)
    {
        while (PeekMessageW( &m, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &m );
        if (count && GetTickCount() - last > 1200)
        {
            printf( "messages=%d sum=%d odd=%d\n", count, sum, odd );
            fflush( stdout );
            count = sum = odd = 0;
            left--;
        }
        Sleep( 5 );
    }
    return 0;
}
