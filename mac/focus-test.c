/* focus-test.exe: who has the keyboard when the browser page of another thread takes it, as in SOLIDWORKS.
   hidden: the page is on a tab that is not shown. shown: it is. closed: its tab is closed while it has the keyboard.
   edit: another hidden window, which Windows allows. 1 means that the main window kept the keyboard or got it back. */
#include <windows.h>
#include <stdio.h>
static HWND top, drawing, tab, page, browser;
static HANDLE ready;
static LRESULT CALLBACK proc( HWND w, UINT m, WPARAM p, LPARAM l ) { if (m == WM_APP) { SetFocus( w ); return 0; } return DefWindowProcW( w, m, p, l ); }
static DWORD WINAPI browser_thread( void *arg )
{
    MSG msg;
    browser = CreateWindowExW( 0, L"Chrome_WidgetWin_1", L"", WS_CHILD | WS_VISIBLE, 0, 0, 50, 50, page, 0, 0, 0 );
    SetEvent( ready );
    while (GetMessageW( &msg, 0, 0, 0 )) DispatchMessageW( &msg );
    return 0;
}
static HWND focus( void )
{
    GUITHREADINFO info = { sizeof(info) };
    MSG msg;
    while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
    GetGUIThreadInfo( GetCurrentThreadId(), &info );
    return info.hwndFocus;
}
static void take( HWND w ) { DWORD_PTR r; SendMessageTimeoutW( w, WM_APP, 0, 0, SMTO_NORMAL, 5000, &r ); }
int main( void )
{
    WNDCLASSW c = { 0, proc };
    HWND edit;
    c.lpszClassName = L"swl"; RegisterClassW( &c );
    c.lpszClassName = L"Chrome_WidgetWin_1"; RegisterClassW( &c );
    top = CreateWindowW( L"swl", L"top", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, 300, 300, 0, 0, 0, 0 );
    drawing = CreateWindowW( L"swl", L"drawing", WS_CHILD | WS_VISIBLE, 0, 0, 100, 100, top, 0, 0, 0 );
    tab = CreateWindowW( L"swl", L"tab", WS_CHILD, 100, 0, 100, 100, top, 0, 0, 0 );
    page = CreateWindowW( L"swl", L"page", WS_CHILD | WS_VISIBLE, 0, 0, 100, 100, tab, 0, 0, 0 );
    edit = CreateWindowW( L"swl", L"edit", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, tab, 0, 0, 0 );
    ready = CreateEventW( 0, 0, 0, 0 );
    CloseHandle( CreateThread( 0, 0, browser_thread, 0, 0, 0 ) );
    while (MsgWaitForMultipleObjects( 1, &ready, FALSE, 5000, QS_ALLINPUT ) == 1) focus();
    SetForegroundWindow( top );
    SetFocus( drawing );
    if (focus() != drawing) { printf( "no focus\n" ); return 1; }
    take( browser ); printf( "hidden=%d ", focus() == drawing );
    SetFocus( drawing ); SetFocus( edit ); printf( "edit=%d ", focus() == drawing );
    SetFocus( drawing ); ShowWindow( tab, SW_SHOW ); focus();
    take( browser ); printf( "shown=%d ", focus() == drawing );
    ShowWindow( tab, SW_HIDE ); printf( "closed=%d\n", focus() != browser );
    fflush( stdout );
    ExitProcess( 0 );
}
