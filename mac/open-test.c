/* Opens a file the way SOLIDWORKS does. It adds a file type of its own when the folder appears, and takes
 * it out when the type changes. If Wine reports a type change after that, SOLIDWORKS reads the text of an
 * entry that is gone, and throws. Prints: error=N opened=0|1 types=N
 * Usage: open-test FOLDER FILE window|panel. With "panel", another program chooses the file. */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <shobjidl.h>
#include <shellapi.h>
#include <setjmp.h>
#include <stdio.h>
#include <wchar.h>

#define FILE_NAME 0x480
#define FILE_TYPE 0x470

static int errors, sent, folders;
static const WCHAR *file;
static HWND dialog;
static WNDPROC original;
static jmp_buf handler;

static LRESULT list( UINT message, WPARAM wp, const WCHAR *text )
{
    return SendMessageW( GetDlgItem( dialog, FILE_TYPE ), message, wp, (LPARAM)text );
}

static void remove_custom(void)
{
    list( CB_DELETESTRING, list( CB_FINDSTRING, -1, L"All Files" ) + 1, NULL );
}

static HRESULT WINAPI query( IFileDialogEvents *iface, REFIID id, void **out )
{
    *out = IsEqualGUID( id, &IID_IUnknown ) || IsEqualGUID( id, &IID_IFileDialogEvents ) ? iface : NULL;
    return *out ? S_OK : E_NOINTERFACE;
}
static ULONG WINAPI ref( IFileDialogEvents *iface ) { return 1; }
static HRESULT WINAPI on_ok( IFileDialogEvents *iface, IFileDialog *dlg ) { return S_OK; }
static HRESULT WINAPI on_changing( IFileDialogEvents *iface, IFileDialog *dlg, IShellItem *item ) { return S_OK; }
static HRESULT WINAPI on_selection( IFileDialogEvents *iface, IFileDialog *dlg ) { return S_OK; }

static HRESULT WINAPI on_folder( IFileDialogEvents *iface, IFileDialog *dlg )
{
    folders++;
    remove_custom();
    list( CB_SETCURSEL, list( CB_INSERTSTRING, list( CB_GETCOUNT, 0, NULL ), L"Custom" ), NULL );
    SetDlgItemTextW( dialog, FILE_NAME, L"*.sldprt;*.sldasm" );
    SendMessageW( dialog, WM_COMMAND, IDOK, 0 );
    return S_OK;
}

static HRESULT WINAPI on_type( IFileDialogEvents *iface, IFileDialog *dlg )
{
    LRESULT current = list( CB_GETCURSEL, 0, NULL );

    sent++;
    remove_custom();
    /* MFC throws here and catches it in the window procedure, past all of comdlg32 */
    if (list( CB_GETLBTEXTLEN, current, NULL ) == CB_ERR) longjmp( handler, 1 );
    return S_OK;
}

static HRESULT WINAPI on_share( IFileDialogEvents *iface, IFileDialog *dlg, IShellItem *item,
                                FDE_SHAREVIOLATION_RESPONSE *response ) { return E_NOTIMPL; }
static HRESULT WINAPI on_overwrite( IFileDialogEvents *iface, IFileDialog *dlg, IShellItem *item,
                                    FDE_OVERWRITE_RESPONSE *response ) { return E_NOTIMPL; }

static IFileDialogEventsVtbl vtbl =
    { query, ref, ref, on_ok, on_changing, on_folder, on_selection, on_share, on_type, on_overwrite };
static IFileDialogEvents events = { &vtbl };

static LRESULT CALLBACK guarded( HWND hwnd, UINT message, WPARAM wp, LPARAM lp )
{
    /* without a frame, longjmp doesn't unwind */
    if (message == WM_INITDIALOG && _setjmp( handler, NULL ))
    {
        errors++;
        return 0;
    }
    return CallWindowProcW( original, hwnd, message, wp, lp );
}

static LRESULT CALLBACK hook( int code, WPARAM wp, LPARAM lp )
{
    WCHAR name[32];

    if (code == HCBT_CREATEWND && !dialog && GetClassNameW( (HWND)wp, name, 32 ) && !wcscmp( name, L"#32770" ))
    {
        dialog = (HWND)wp;
        original = (WNDPROC)SetWindowLongPtrW( dialog, GWLP_WNDPROC, (LONG_PTR)guarded );
    }
    return CallNextHookEx( NULL, code, wp, lp );
}

static void CALLBACK choose( HWND hwnd, UINT message, UINT_PTR id, DWORD time )
{
    KillTimer( NULL, id );
    SetDlgItemTextW( dialog, FILE_NAME, file );
    PostMessageW( dialog, WM_COMMAND, IDOK, 0 );
}

static void finish( int opened )
{
    printf( "error=%d opened=%d types=%d folders=%d\n", errors, opened, sent, folders );
    fflush( stdout );
    ExitProcess( errors || opened != 1 );
}

/* Leaving the damaged window raises this, and SOLIDWORKS never gets the file. */
static LONG CALLBACK exception( EXCEPTION_POINTERS *e )
{
    if (e->ExceptionRecord->ExceptionCode == 0xc015000f) finish( 0 );
    return EXCEPTION_CONTINUE_SEARCH;
}

static DWORD WINAPI watchdog( void *arg )
{
    Sleep( 40000 );
    finish( -1 );
    return 0;
}

int main(void)
{
    static const COMDLG_FILTERSPEC types[] =
        { { L"Part", L"*.sldprt" }, { L"Assembly", L"*.sldasm" }, { L"All Files", L"*.*" } };
    IFileOpenDialog *open;
    IShellItem *item;
    WCHAR **argv, *path;
    DWORD cookie;
    int argc, opened = 0;

    argv = CommandLineToArgvW( GetCommandLineW(), &argc );
    if (argc != 4) return 3;
    file = argv[2];
    AddVectoredExceptionHandler( 1, exception );
    CloseHandle( CreateThread( NULL, 0, watchdog, NULL, 0, NULL ) );
    CoInitializeEx( NULL, COINIT_APARTMENTTHREADED );
    SetWindowsHookExW( WH_CBT, hook, NULL, GetCurrentThreadId() );
    if (CoCreateInstance( &CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, (void **)&open )) return 4;
    IFileOpenDialog_SetFileTypes( open, 3, types );
    IFileOpenDialog_SetFileTypeIndex( open, 1 );
    if (SHCreateItemFromParsingName( argv[1], NULL, &IID_IShellItem, (void **)&item )) return 5;
    IFileOpenDialog_SetFolder( open, item );
    IFileOpenDialog_Advise( open, &events, &cookie );
    if (!wcscmp( argv[3], L"window" )) SetTimer( NULL, 0, 3000, choose );
    if (!IFileOpenDialog_Show( open, NULL ) && !IFileOpenDialog_GetResult( open, &item ) &&
        !IShellItem_GetDisplayName( item, SIGDN_FILESYSPATH, &path ))
        opened = wcslen( path ) > wcslen( file ) && !_wcsicmp( path + wcslen( path ) - wcslen( file ), file );
    finish( opened );
    return 0;
}
