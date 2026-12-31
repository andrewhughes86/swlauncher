/* Sends messages to a window whose thread has hooks, as in SOLIDWORKS, and changes the hooks in every way while
 * they run. Has to be called sldworks.exe. Prints "message=N wrong=M": nanoseconds for one message, wrong results. */
#include <windows.h>
#include <stdio.h>
#include <string.h>

static HHOOK hooks[4];
static char seen[64];
static int wrong, remove_in, remove_which, add_in = -1, nested;
static HWND window;

static LRESULT step( int n, int code, WPARAM wp, LPARAM lp )
{
    UINT message = ((CWPSTRUCT *)lp)->message;
    if (n == 3) message = ((CWPRETSTRUCT *)lp)->message;
    if (message == WM_USER) { size_t len = strlen( seen ); if (len < 60) { seen[len] = '0' + n; seen[len + 1] = 0; } }
    if (message == WM_USER && remove_in == n + 1)
    {
        remove_in = 0;
        UnhookWindowsHookEx( hooks[remove_which] );
        hooks[remove_which] = 0;
    }
    if (message == WM_USER && nested == n + 1)
    {
        nested = 0;
        SendMessageW( window, WM_USER + 1, 0, 0 );
    }
    return CallNextHookEx( hooks[n], code, wp, lp );
}
static LRESULT CALLBACK hook0( int code, WPARAM wp, LPARAM lp ) { return step( 0, code, wp, lp ); }
static LRESULT CALLBACK hook1( int code, WPARAM wp, LPARAM lp ) { return step( 1, code, wp, lp ); }
static LRESULT CALLBACK hook2( int code, WPARAM wp, LPARAM lp );
static LRESULT CALLBACK hook3( int code, WPARAM wp, LPARAM lp ) { return step( 3, code, wp, lp ); }
static HOOKPROC procs[4] = { hook0, hook1, hook2, hook3 };

static void set( int n, DWORD tid )
{
    if (!(hooks[n] = SetWindowsHookExW( n == 3 ? WH_CALLWNDPROCRET : WH_CALLWNDPROC, procs[n], 0, tid ))) wrong++;
}
static LRESULT CALLBACK hook2( int code, WPARAM wp, LPARAM lp )
{
    if (add_in >= 0) { int n = add_in; add_in = -1; set( n, GetCurrentThreadId() ); }
    return step( 2, code, wp, lp );
}
static void clear( void )
{
    int i;
    for (i = 0; i < 4; i++) if (hooks[i]) { UnhookWindowsHookEx( hooks[i] ); hooks[i] = 0; }
}
static LRESULT CALLBACK proc( HWND hwnd, UINT msg, WPARAM wp, LPARAM lp )
{
    if (msg == WM_USER) strcat( seen, "w" );
    if (msg == WM_USER || msg == WM_USER + 1) return 7;
    return DefWindowProcW( hwnd, msg, wp, lp );
}
static void expect( const char *step, const char *wanted )
{
    seen[0] = 0;
    if (SendMessageW( window, WM_USER, 0, 0 ) != 7) wrong++;
    if (!strcmp( seen, wanted )) return;
    fprintf( stderr, "%s: %s instead of %s\n", step, seen, wanted );
    wrong++;
}
static DWORD WINAPI other_thread( void *tid ) { set( 1, (DWORD)(ULONG_PTR)tid ); Sleep( 200 ); return 0; }
static DWORD WINAPI remover( void *arg ) { UnhookWindowsHookEx( hooks[1] ); hooks[1] = 0; return 0; }

int main( void )
{
    WNDCLASSW class = { .lpfnWndProc = proc, .lpszClassName = L"hook-test" };
    DWORD tid = GetCurrentThreadId();
    LARGE_INTEGER a, b, f;
    double best = 1e12;
    HANDLE thread;
    int i, j;

    RegisterClassW( &class );
    window = CreateWindowW( L"hook-test", L"", WS_POPUP, 0, 0, 10, 10, 0, 0, 0, 0 );

    for (j = 0; j < 3; j++)     /* with a chain that is known, and one that is not */
    {
        expect( "none", "w" );
        set( 0, tid ); expect( "one", "0w" ); if (j) expect( "one", "0w" );
        set( 1, tid ); expect( "two", "10w" ); if (j) expect( "two", "10w" );
        set( 2, tid ); expect( "three", "210w" ); if (j) expect( "three", "210w" );
        set( 3, tid ); expect( "after", "210w3" ); if (j) expect( "after", "210w3" );
        nested = 2; expect( "nested", "210w3" );
        nested = 3; expect( "nested", "210w3" ); expect( "after nested", "210w3" );
        /* the hook in the middle goes while the first runs */
        remove_in = 3; remove_which = 1; expect( "next one removed", "20w3" ); expect( "next one gone", "20w3" );
        clear(); expect( "none", "w" );
        set( 0, tid ); set( 1, tid ); set( 2, tid ); if (j) expect( "again", "210w" );
        /* the last goes while the middle runs */
        remove_in = 2; remove_which = 0; expect( "last removed", "21w" ); expect( "last gone", "21w" );
        /* replaced: the same number of hooks, but another one */
        UnhookWindowsHookEx( hooks[1] ); hooks[1] = 0; set( 0, tid ); expect( "replaced", "02w" );
        /* one that comes first is added while a chain runs: it sees the next message */
        add_in = 1; expect( "added", "02w" ); expect( "after added", "102w" );
        clear();
        /* by another thread */
        set( 0, tid ); expect( "one", "0w" );
        thread = CreateThread( NULL, 0, other_thread, (void *)(ULONG_PTR)tid, 0, NULL );
        while (!hooks[1]) Sleep( 1 );
        expect( "other thread", "10w" );
        WaitForSingleObject( thread, INFINITE );
        expect( "other thread gone", "10w" );
        WaitForSingleObject( CreateThread( NULL, 0, remover, NULL, 0, NULL ), INFINITE );
        expect( "removed by other thread", "0w" );
        clear();
    }

    set( 0, tid ); set( 1, tid ); set( 3, tid );
    QueryPerformanceFrequency( &f );
    for (i = 0; i < 20; i++)
    {
        QueryPerformanceCounter( &a );
        for (j = 0; j < 500; j++) SendMessageW( window, WM_USER + 1, 0, 0 );
        QueryPerformanceCounter( &b );
        if ((b.QuadPart - a.QuadPart) * 2e6 / f.QuadPart < best) best = (b.QuadPart - a.QuadPart) * 2e6 / f.QuadPart;
    }
    printf( "message=%.0f wrong=%d\n", best, wrong );
    return 0;
}
