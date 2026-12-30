/* Scrolls a panel the way .NET does, without letting it paint in between, and counts the wrong pixels
 * that are in the window's picture at that moment. Has to be called sldworks.exe: the patch in
 * install.sh only works in there. Prints the count for a .NET-like panel and for any other one. */
#include <windows.h>
#include <stdio.h>

#define W 300
#define H 400
#define ROWS 60

static LRESULT CALLBACK row_proc( HWND w, UINT m, WPARAM a, LPARAM b )
{
    if (m == WM_PAINT)
    {
        int n = GetWindowLongPtrW( w, GWLP_USERDATA );
        PAINTSTRUCT p;
        HDC dc = BeginPaint( w, &p );
        RECT r;
        HBRUSH brush = CreateSolidBrush( RGB( n * 37 % 256, n * 91 % 256, n * 53 % 256 ) );
        GetClientRect( w, &r );
        FillRect( dc, &r, brush );
        DeleteObject( brush );
        EndPaint( w, &p );
        return 0;
    }
    return DefWindowProcW( w, m, a, b );
}

static void pump( int ms )
{
    DWORD end = GetTickCount() + ms;
    MSG m;
    while ((int)(end - GetTickCount()) > 0)
    {
        while (PeekMessageW( &m, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &m );
        Sleep( 5 );
    }
}

static void shot( HWND w, DWORD *bits )
{
    BITMAPINFO info = {{ sizeof(info.bmiHeader), W, -H, 1, 32, BI_RGB }};
    HDC dc = GetDC( w ), mem = CreateCompatibleDC( dc );
    void *data;
    HBITMAP bmp = CreateDIBSection( mem, &info, DIB_RGB_COLORS, &data, NULL, 0 );
    SelectObject( mem, bmp );
    BitBlt( mem, 0, 0, W, H, dc, 0, 0, SRCCOPY );
    GdiFlush();
    memcpy( bits, data, W * H * 4 );
    DeleteDC( mem );
    DeleteObject( bmp );
    ReleaseDC( w, dc );
}

static int wrong_after_scroll( const WCHAR *class )
{
    static DWORD during[W * H], right[W * H];
    WNDCLASSW c = { .lpfnWndProc = DefWindowProcW, .lpszClassName = class, .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1) };
    HWND top, panel;
    int i, wrong = 0;

    RegisterClassW( &c );
    top = CreateWindowW( L"top", L"scroll test", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 50, 50, W + 60, H + 80, 0, 0, 0, 0 );
    panel = CreateWindowW( class, L"", WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN, 0, 0, W, H, top, 0, 0, 0 );
    for (i = 0; i < ROWS; i++)
    {
        HWND row = CreateWindowW( L"row", L"", WS_CHILD | WS_VISIBLE, 10, i * 20, W - 20, 18, panel, 0, 0, 0 );
        SetWindowLongPtrW( row, GWLP_USERDATA, i + 1 );
    }
    pump( 1000 );
    for (i = 0; i < 10; i++)
        ScrollWindowEx( panel, 0, -13, NULL, NULL, NULL, NULL, SW_SCROLLCHILDREN | SW_INVALIDATE | SW_ERASE );
    shot( panel, during );
    RedrawWindow( panel, NULL, 0, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW );
    pump( 300 );
    shot( panel, right );
    for (i = 0; i < W * H; i++) wrong += (during[i] ^ right[i]) & 0xffffff ? 1 : 0;
    /* The picture itself has to be there, otherwise two empty ones would look fine. */
    if ((right[H / 2 * W + W / 2] & 0xffffff) == 0 && (right[(H / 2 + 20) * W + W / 2] & 0xffffff) == 0) wrong = -1;
    DestroyWindow( top );
    return wrong;
}

int main( void )
{
    WNDCLASSW top = { .lpfnWndProc = DefWindowProcW, .lpszClassName = L"top", .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1) };
    WNDCLASSW row = { .lpfnWndProc = row_proc, .lpszClassName = L"row" };
    RegisterClassW( &top );
    RegisterClassW( &row );
    printf( "net=%d other=%d\n", wrong_after_scroll( L"WindowsForms10.Window.8.app.0.test" ), wrong_after_scroll( L"OtherPanel" ) );
    return 0;
}
