/* Walks through about 800 windows the way SOLIDWORKS does after every picture, and asks for the network as it
 * does then. Has to be called sldworks.exe. Also moves, adds and removes windows in every way and compares
 * each answer of GetWindow() with the list of the server.
 * Prints "walk=N wrong=M network=K": microseconds for one walk, wrong answers, microseconds for one question. */
#define COBJMACROS
#include <windows.h>
#include <netlistmgr.h>
#include <stdio.h>
#include <stdlib.h>

static const CLSID network_list = {0xdcb00c01,0x570f,0x4a9b,{0x8d,0x69,0x19,0x9f,0xdb,0xa5,0x72,0x3b}};
static const IID network_list_iid = {0xdcb00000,0x570f,0x4a9b,{0x8d,0x69,0x19,0x9f,0xdb,0xa5,0x72,0x3b}};
static HWND list[4096], parents[4096];
static int count, wrong, checks, visited;
static volatile LONG stop;

static double now(void)
{
    LARGE_INTEGER t, f;
    QueryPerformanceCounter( &t );
    QueryPerformanceFrequency( &f );
    return t.QuadPart * 1e6 / f.QuadPart;
}

static HWND add( HWND parent )
{
    return CreateWindowExW( 0, L"static", L"", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, parent, 0, 0, 0 );
}

/* as MFC's CWnd::SendMessageToDescendants */
static void walk( HWND hwnd )
{
    HWND child;
    for (child = GetTopWindow( hwnd ); child; child = GetWindow( child, GW_HWNDNEXT ))
    {
        SendMessageW( child, WM_USER + 1000, 0, 0 );
        visited++;
        walk( child );
    }
}

static BOOL CALLBACK collect( HWND hwnd, LPARAM lp )
{
    if (count < 4096) list[count++] = hwnd;
    return TRUE;
}

static void expect( HWND hwnd, UINT rel, HWND wanted, const char *step )
{
    HWND got = GetWindow( hwnd, rel );
    checks++;
    if (got == wanted) return;
    if (wrong++ < 10) fprintf( stderr, "%s: window %p, relation %u: %p instead of %p\n", step, hwnd, rel, got, wanted );
}

/* EnumChildWindows() asks the server for the whole list, and GetAncestor() knows the parent */
static void check( HWND root, const char *step )
{
    int i, j;

    count = 0;
    EnumChildWindows( root, collect, 0 );
    for (i = 0; i < count; i++) parents[i] = GetAncestor( list[i], GA_PARENT );
    for (i = 0; i < count; i++)
    {
        HWND next = 0, prev = 0, child = 0;
        for (j = i + 1; j < count && !next; j++) if (parents[j] == parents[i]) next = list[j];
        for (j = i - 1; j >= 0 && !prev; j--) if (parents[j] == parents[i]) prev = list[j];
        if (i + 1 < count && parents[i + 1] == list[i]) child = list[i + 1];
        expect( list[i], GW_HWNDNEXT, next, step );
        expect( list[i], GW_HWNDPREV, prev, step );
        expect( list[i], GW_CHILD, child, step );
    }
    if (count) expect( root, GW_CHILD, list[0], step );
}

static HWND shared_parent;

static DWORD WINAPI other_thread( void *arg )
{
    MSG msg;
    HWND a = add( shared_parent ), b = add( shared_parent );
    while (!stop)
    {
        SetWindowPos( a, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE );
        SetWindowPos( b, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE );
        while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
    }
    DestroyWindow( a );
    DestroyWindow( b );
    return 0;
}

static void pump( DWORD time )
{
    DWORD end = GetTickCount() + time;
    MSG msg;
    while ((int)(end - GetTickCount()) > 0)
    {
        while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
        Sleep( 1 );
    }
}

/* another program: puts a window of its own between ours, and moves it when told to */
static int child_program( HWND parent )
{
    HWND hwnd = add( parent );
    MSG msg;
    add( hwnd );
    PostMessageW( GetAncestor( parent, GA_ROOT ), WM_USER + 2000, 0, (LPARAM)hwnd );
    while (GetMessageW( &msg, 0, 0, 0 ) > 0)
    {
        if (msg.message == WM_USER + 2001)
        {
            SetWindowPos( hwnd, msg.wParam ? HWND_TOP : HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE );
            SetEvent( OpenEventW( EVENT_MODIFY_STATE, FALSE, L"swl-moved" ) );
        }
        if (msg.message == WM_USER + 2002) break;
        DispatchMessageW( &msg );
    }
    DestroyWindow( hwnd );
    return 0;
}

int main( int argc, char **argv )
{
    HWND root, frames[8], all[1024], foreign = 0;
    double best = 1e12, start, network = 0;
    INetworkListManager *manager;
    PROCESS_INFORMATION info;
    STARTUPINFOA si = { sizeof(si) };
    char path[MAX_PATH], command[MAX_PATH + 40];
    HANDLE thread, moved;
    int i, j, n = 0;
    MSG msg;

    if (argc > 1) return child_program( (HWND)(ULONG_PTR)strtoull( argv[1], NULL, 16 ) );

    root = CreateWindowExW( 0, L"static", L"root", WS_OVERLAPPEDWINDOW, 0, 0, 400, 300, 0, 0, 0, 0 );
    for (i = 0; i < 8; i++)
    {
        HWND parent = frames[i] = all[n++] = add( root );
        for (j = 0; j < 99; j++)
        {
            all[n] = add( parent );
            if (j % 12 == 5) parent = all[n];
            else if (j % 12 == 11) parent = frames[i];
            n++;
        }
    }
    pump( 100 );

    for (i = 0; i < 12; i++)
    {
        start = now();
        visited = 0;
        walk( root );
        start = now() - start;
        if (start < best) best = start;
    }
    if (visited != n) { fprintf( stderr, "the walk saw %d of %d windows\n", visited, n ); wrong++; }

    check( root, "start" );
    srand( 1 );
    for (i = 0; i < 40; i++)
    {
        HWND a = all[rand() % n], b = all[rand() % n];
        walk( root );
        SetWindowPos( a, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE );
        expect( a, GW_HWNDPREV, 0, "to the top" );
        SetWindowPos( a, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE );
        expect( a, GW_HWNDNEXT, 0, "to the bottom" );
        if (i % 8 == 0) check( root, "order" );
        walk( root );
        if (a != b && !IsChild( a, b ))
        {
            SetParent( a, b );
            expect( b, GW_CHILD, a, "new parent" );
            if (i % 8 == 1) check( root, "new parent" );
        }
        walk( root );
        a = add( b );
        if (GetWindow( a, GW_HWNDPREV ) == 0) expect( b, GW_CHILD, a, "new window" );
        if (i % 8 == 2) check( root, "new window" );
        walk( root );
        DestroyWindow( a );
        if (i % 8 == 3) check( root, "removed window" );
    }

    /* another thread changes the order all the time: whatever is answered, nothing may hang or crash */
    shared_parent = frames[0];
    thread = CreateThread( NULL, 0, other_thread, NULL, 0, NULL );
    for (start = now(); now() - start < 1e6;) { walk( root ); while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg ); }
    stop = 1;
    while (MsgWaitForMultipleObjects( 1, &thread, FALSE, 5000, QS_ALLINPUT ) == WAIT_OBJECT_0 + 1)
        while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
    pump( 20 );
    check( root, "after the other thread" );

    /* the browser of SOLIDWORKS is another program with windows inside */
    moved = CreateEventW( NULL, FALSE, FALSE, L"swl-moved" );
    GetModuleFileNameA( NULL, path, sizeof(path) );
    sprintf( command, "\"%s\" %llx", path, (unsigned long long)(ULONG_PTR)frames[1] );
    if (!CreateProcessA( NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &si, &info )) return 1;
    for (start = now(); !foreign && now() - start < 20e6; Sleep( 1 ))
        while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE ))
        {
            if (msg.message == WM_USER + 2000) foreign = (HWND)msg.lParam;
            DispatchMessageW( &msg );
        }
    if (!foreign) { fprintf( stderr, "no window of the other program\n" ); wrong++; }
    else
    {
        pump( 50 );
        check( root, "other program" );
        for (i = 0; i < 20; i++)
        {
            walk( root );
            PostMessageW( foreign, WM_USER + 2001, i % 2, 0 );
            for (start = now(); WaitForSingleObject( moved, 0 ) && now() - start < 5e6;)
                while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
            pump( 10 );
            expect( foreign, i % 2 ? GW_HWNDPREV : GW_HWNDNEXT, 0, "moved by the other program" );
        }
        walk( root );
        PostMessageW( foreign, WM_USER + 2002, 0, 0 );
        for (start = now(); WaitForSingleObject( info.hProcess, 0 ) && now() - start < 10e6;)
            while (PeekMessageW( &msg, 0, 0, 0, PM_REMOVE )) DispatchMessageW( &msg );
        pump( 10 );
        check( root, "other program gone" );
    }

    CoInitialize( NULL );
    for (i = 0; i < 21; i++)
    {
        VARIANT_BOOL connected;
        start = now();
        if (CoCreateInstance( &network_list, NULL, CLSCTX_INPROC_SERVER, &network_list_iid, (void **)&manager )) return 2;
        INetworkListManager_IsConnectedToInternet( manager, &connected );
        INetworkListManager_Release( manager );
        if (i) network += (now() - start) / 20;
        else fprintf( stderr, "internet: %d\n", connected );
    }
    fprintf( stderr, "%d answers checked\n", checks );
    printf( "walk=%.0f wrong=%d network=%.0f\n", best, wrong, network );
    return 0;
}
