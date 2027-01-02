/* watch.exe PROGRAM.EXE: writes down what happens around the clicks in a program, until a line arrives on stdin.
 * Changes nothing in it. Times are those of Wine's log (GetTickCount), so that both can be compared. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

#define MAX 4000
struct entry { HWND hwnd, parent; DWORD tid; RECT rect; LONG style; BOOL visible, enabled; };
static struct entry now[MAX], before[MAX];
static int count, old_count;
static DWORD target;
static const char *program;
static volatile LONG stopping;

static void stamp(void) { DWORD t = GetTickCount(); printf( "%lu.%03lu ", t / 1000, t % 1000 ); }

static BOOL CALLBACK find( HWND hwnd, LPARAM param )
{
    char path[MAX_PATH] = "", *name;
    DWORD pid, size = sizeof(path);
    HANDLE process;

    GetWindowThreadProcessId( hwnd, &pid );
    if (!(process = OpenProcess( PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid ))) return TRUE;
    QueryFullProcessImageNameA( process, 0, path, &size );
    CloseHandle( process );
    name = strrchr( path, '\\' );
    if (_stricmp( name ? name + 1 : path, program )) return TRUE;
    target = pid;
    return FALSE;
}

static void describe( HWND hwnd )
{
    char class[120] = "", text[60] = "";
    RECT r = {0};
    DWORD pid = 0, tid = GetWindowThreadProcessId( hwnd, &pid );

    if (!hwnd) { printf( "nothing" ); return; }
    GetClassNameA( hwnd, class, sizeof(class) );
    {
        WCHAR wide[40] = {0};
        InternalGetWindowText( hwnd, wide, 40 );
        WideCharToMultiByte( CP_UTF8, 0, wide, -1, text, sizeof(text), NULL, NULL );
        text[sizeof(text) - 1] = 0;
    }
    GetWindowRect( hwnd, &r );
    printf( "%p [%s] \"%s\" pid %lx tid %lx (%ld,%ld)-(%ld,%ld) style %08lx ex %08lx%s%s", hwnd, class, text, pid, tid,
            r.left, r.top, r.right, r.bottom, (ULONG)GetWindowLongA( hwnd, GWL_STYLE ), (ULONG)GetWindowLongA( hwnd, GWL_EXSTYLE ),
            IsWindowVisible( hwnd ) ? "" : " HIDDEN", IsWindowEnabled( hwnd ) ? "" : " DISABLED" );
}

static BOOL CALLBACK add( HWND hwnd, LPARAM param )
{
    struct entry *e = &now[count];
    if (count == MAX) return FALSE;
    memset( e, 0, sizeof(*e) );
    e->hwnd = hwnd;
    e->parent = GetAncestor( hwnd, GA_PARENT );
    e->tid = GetWindowThreadProcessId( hwnd, NULL );
    GetWindowRect( hwnd, &e->rect );
    e->style = GetWindowLongA( hwnd, GWL_STYLE );
    e->visible = IsWindowVisible( hwnd );
    e->enabled = !(e->style & WS_DISABLED);
    count++;
    return TRUE;
}

static BOOL CALLBACK add_top( HWND hwnd, LPARAM param )
{
    DWORD pid;
    GetWindowThreadProcessId( hwnd, &pid );
    if (pid == target) { add( hwnd, 0 ); EnumChildWindows( hwnd, add, 0 ); }
    return TRUE;
}

static int compare( const void *a, const void *b )
{
    ULONG_PTR x = (ULONG_PTR)((const struct entry *)a)->hwnd, y = (ULONG_PTR)((const struct entry *)b)->hwnd;
    return x < y ? -1 : x > y;
}

/* what appeared, vanished or changed since the last look; hidden windows that stay hidden do not matter */
static void changes(void)
{
    int i = 0, j = 0, shown = 0;

    memcpy( before, now, sizeof(now) );
    old_count = count;
    count = 0;
    EnumWindows( add_top, 0 );
    qsort( now, count, sizeof(now[0]), compare );
    while ((i < old_count || j < count) && shown < 150)
    {
        struct entry *o = i < old_count ? &before[i] : NULL, *n = j < count ? &now[j] : NULL;
        int order = !o ? 1 : !n ? -1 : compare( o, n );

        if (order < 0)
        {
            if (o->visible) { stamp(); printf( "gone    %p\n", o->hwnd ); shown++; }
            i++;
        }
        else if (order > 0)
        {
            if (n->visible) { stamp(); printf( "new     " ); describe( n->hwnd ); printf( " parent %p\n", n->parent ); shown++; }
            j++;
        }
        else
        {
            if ((o->visible || n->visible) && (o->visible != n->visible || o->enabled != n->enabled || o->parent != n->parent ||
                memcmp( &o->rect, &n->rect, sizeof(RECT) )))
            {
                stamp(); printf( "changed " ); describe( n->hwnd ); printf( " parent %p (was%s%s, parent %p)\n", n->parent,
                    o->visible ? " visible" : " hidden", o->enabled ? "" : " disabled", o->parent );
                shown++;
            }
            i++; j++;
        }
    }
    if (shown == 150) printf( "  ... and more\n" );
}

static HWND deepest( POINT point )
{
    HWND hwnd = GetDesktopWindow(), child;
    for (;;)
    {
        POINT p = point;
        ScreenToClient( hwnd, &p );
        child = ChildWindowFromPointEx( hwnd, p, CWP_SKIPINVISIBLE | CWP_SKIPTRANSPARENT );
        if (!child || child == hwnd) return hwnd;
        hwnd = child;
    }
}

static void answer_time( HWND hwnd )
{
    DWORD_PTR result;
    DWORD start = GetTickCount();
    BOOL ok = SendMessageTimeoutA( hwnd, WM_NULL, 0, 0, SMTO_ABORTIFHUNG, 1500, &result ) != 0;
    printf( ok ? "answers in %lu ms" : "DOES NOT ANSWER (%lu ms)", GetTickCount() - start );
}

static void thread_state( DWORD tid )
{
    GUITHREADINFO info = { sizeof(info) };
    if (!GetGUIThreadInfo( tid, &info )) { printf( "  thread %lx: no information\n", tid ); return; }
    printf( "  thread %lx flags %lx\n    active  ", tid, info.flags ); describe( info.hwndActive );
    printf( "\n    focus   " ); describe( info.hwndFocus );
    printf( "\n    capture " ); describe( info.hwndCapture );
    printf( "\n" );
}

static void click( const char *what )
{
    POINT p;
    HWND hwnd, h;

    GetCursorPos( &p );
    hwnd = deepest( p );
    stamp(); printf( "%s at %ld,%ld\n", what, p.x, p.y );
    for (h = hwnd; h && h != GetDesktopWindow(); h = GetAncestor( h, GA_PARENT )) { printf( "    " ); describe( h ); printf( "\n" ); }
    if ((h = WindowFromPoint( p )) != hwnd) { printf( "  but WindowFromPoint says " ); describe( h ); printf( "\n" ); }
    printf( "  it " ); answer_time( hwnd ); printf( "\n" );
    thread_state( GetWindowThreadProcessId( hwnd, NULL ) );
    fflush( stdout );
}

/* Shortcuts as they arrive in Wine. Keys are only looked at while Ctrl or Alt is down, and F1 to F12: never what is typed. */
static DWORD WINAPI watch_keys( void *arg )
{
    static const struct { int vkey; const char *name; } held[] = { { VK_CONTROL, "Ctrl" }, { VK_MENU, "Alt" }, { VK_SHIFT, "Shift" }, { VK_LWIN, "Win" } };
    BOOL down[256] = { 0 };
    int i;

    while (!stopping)
    {
        BOOL shortcut;
        for (i = 0; i < 4; i++)
        {
            BOOL now = GetAsyncKeyState( held[i].vkey ) < 0;
            if (now == down[held[i].vkey]) continue;
            down[held[i].vkey] = now;
            if (held[i].vkey == VK_SHIFT && !down[VK_CONTROL] && !down[VK_MENU]) continue;
            _lock_file( stdout );
            stamp(); printf( "KEY %s %s\n", held[i].name, now ? "down" : "up" );
            _unlock_file( stdout );
        }
        shortcut = down[VK_CONTROL] || down[VK_MENU];
        for (i = 8; i < 0xe0; i++)
        {
            BOOL now;
            if ((i >= VK_SHIFT && i <= VK_MENU) || i == VK_LWIN || i == VK_RWIN || (i >= VK_LSHIFT && i <= VK_RMENU)) continue;
            if (!shortcut && !down[i] && !(i >= VK_F1 && i <= VK_F12)) continue;
            now = GetAsyncKeyState( i ) < 0;
            if (now == down[i]) continue;
            down[i] = now;
            _lock_file( stdout );
            stamp(); printf( "KEY %s%s%s%02x %c %s\n", down[VK_CONTROL] ? "Ctrl+" : "", down[VK_MENU] ? "Alt+" : "", down[VK_SHIFT] ? "Shift+" : "",
                             i, (i >= '0' && i <= 'Z') ? i : '-', now ? "down" : "up" );
            if (now)
            {
                GUITHREADINFO info = { sizeof(info) };
                GetGUIThreadInfo( 0, &info );
                printf( "    flags %lx foreground ", info.flags ); describe( GetForegroundWindow() );
                printf( "\n    focus " ); describe( info.hwndFocus ); printf( "\n" );
            }
            _unlock_file( stdout );
            fflush( stdout );
        }
        Sleep( 4 );
    }
    return 0;
}

static DWORD WINAPI wait_for_line( void *arg ) { getchar(); InterlockedExchange( &stopping, 1 ); return 0; }

int main( int argc, char **argv )
{
    HWND foreground = 0, focus = 0, capture = 0;
    DWORD looked = 0, soon = 0, seen[64];
    BOOL down = FALSE;
    int i, j, threads = 0;

    program = argc > 1 ? argv[1] : "sldworks.exe";
    SetProcessDPIAware();
    while (!target) { EnumWindows( find, 0 ); if (!target) Sleep( 500 ); }
    stamp(); printf( "watching process %lx\n", target ); fflush( stdout );
    CloseHandle( CreateThread( NULL, 0, wait_for_line, NULL, 0, NULL ) );
    CloseHandle( CreateThread( NULL, 0, watch_keys, NULL, 0, NULL ) );
    while (!stopping)
    {
        GUITHREADINFO info = { sizeof(info) };
        HWND front = GetForegroundWindow();
        BOOL pressed = GetAsyncKeyState( VK_LBUTTON ) < 0;
        HANDLE process;

        if (pressed != down)
        {
            down = pressed;
            click( down ? "MOUSE DOWN" : "MOUSE UP" );
            soon = GetTickCount() + 400;
        }
        GetGUIThreadInfo( 0, &info );
        if (front != foreground) { foreground = front; stamp(); printf( "foreground " ); describe( front ); printf( "\n" ); }
        if (info.hwndFocus != focus) { focus = info.hwndFocus; stamp(); printf( "focus " ); describe( focus ); printf( "\n" ); }
        if (info.hwndCapture != capture) { capture = info.hwndCapture; stamp(); printf( "capture " ); describe( capture ); printf( "\n" ); }
        if ((soon && (LONG)(GetTickCount() - soon) >= 0) || GetTickCount() - looked > 4000)
        {
            changes();
            soon = 0;
            looked = GetTickCount();
            fflush( stdout );
            if (!(process = OpenProcess( SYNCHRONIZE, FALSE, target ))) break;
            CloseHandle( process );
        }
        Sleep( 25 );
    }
    stamp(); printf( "THE END: every visible window\n" );
    changes();
    for (i = 0; i < count; i++)
    {
        if (now[i].visible) { printf( "  " ); describe( now[i].hwnd ); printf( " parent %p\n", now[i].parent ); }
        for (j = 0; j < threads && seen[j] != now[i].tid; j++) {}
        if (j == threads && threads < 64)
        {
            seen[threads++] = now[i].tid;
            printf( "  thread %lx ", now[i].tid ); answer_time( now[i].hwnd ); printf( "\n" );
            thread_state( now[i].tid );
        }
    }
    fflush( stdout );
    ExitProcess( 0 );
}
