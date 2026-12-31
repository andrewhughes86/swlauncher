/* Prints every key a Windows program gets, with the modifiers held, as "ctrl+shift+4F" (the last
 * part is the virtual key in hex). Stops after argv[1] seconds. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static LRESULT CALLBACK proc( HWND w, UINT m, WPARAM a, LPARAM b )
{
    switch (m)
    {
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
        if (a == VK_CONTROL || a == VK_SHIFT || a == VK_MENU) return 0;
        printf( "%s%s%s%02X\n", GetKeyState( VK_CONTROL ) < 0 ? "ctrl+" : "", GetKeyState( VK_MENU ) < 0 ? "alt+" : "",
                GetKeyState( VK_SHIFT ) < 0 ? "shift+" : "", (int)a );
        fflush( stdout );
        return 0;
    case WM_KEYUP:
    case WM_SYSKEYUP:
    case WM_SYSCOMMAND:
        return 0;
    case WM_KILLFOCUS:
        printf( "focus lost\n" );
        fflush( stdout );
        break;
    }
    return DefWindowProcW( w, m, a, b );
}

int main( int argc, char **argv )
{
    WNDCLASSW c = { .lpfnWndProc = proc, .lpszClassName = L"keys", .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1) };
    DWORD start = GetTickCount(), length = 1000 * (argc > 1 ? atoi( argv[1] ) : 60);
    MSG m;

    RegisterClassW( &c );
    SetForegroundWindow( CreateWindowExW( 0, L"keys", L"keys test", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 600, 400, 0, 0, 0, 0 ) );
    while (GetTickCount() - start < length)
    {
        while (PeekMessageW( &m, 0, 0, 0, PM_REMOVE )) { TranslateMessage( &m ); DispatchMessageW( &m ); }
        Sleep( 5 );
    }
    return 0;
}
