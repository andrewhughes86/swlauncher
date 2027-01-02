/* relation-test.exe DLL: a button that draws itself and is captured while the mouse is over it, like those for
   sketch relations in the PropertyManager of SOLIDWORKS. Clicks it, and two others. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
static int clicks; static WNDPROC old;
static LRESULT CALLBACK parent_proc(HWND w,UINT m,WPARAM p,LPARAM l){if(m==WM_COMMAND&&HIWORD(p)==BN_CLICKED)clicks++;return DefWindowProcW(w,m,p,l);}
static LRESULT CALLBACK hover(HWND w,UINT m,WPARAM p,LPARAM l)
{
    if(getenv("SWL_TRACE")&&m!=WM_SETCURSOR&&m!=WM_NCHITTEST)printf("[%x %lx %lx] ",m,(long)p,(long)l);
    if(m==WM_MOUSEMOVE&&GetCapture()!=w)SetCapture(w);
    if(m==WM_CAPTURECHANGED&&(HWND)l==w){LRESULT r=CallWindowProcW(old,w,m,p,l);ReleaseCapture();return r;}
    return CallWindowProcW(old,w,m,p,l);
}
static int click(HWND page,HMODULE dll,int id,DWORD style,int track)
{
    HWND dialog=CreateWindowW(L"swl",L"",WS_CHILD|WS_VISIBLE,0,0,200,200,page,0,0,0);
    HWND b=CreateWindowExW(0,L"swlbutton",L"&Horizontal",WS_CHILD|WS_VISIBLE|style,0,0,100,40,dialog,(HMENU)(UINT_PTR)id,GetModuleHandleW(0),0);
    WCHAR module[MAX_PATH]=L"?"; HMODULE from=0; GetModuleHandleExW(6,(WCHAR*)GetClassLongPtrW(b,GCLP_WNDPROC),&from); GetModuleFileNameW(from,module,MAX_PATH);
    LPARAM at=MAKELPARAM(10,10);
    if(!b){printf("no button %lu\n",GetLastError());return -1;}
    if(!id){printf("class from %ls\n",module);return 0;}
    if(track)old=(WNDPROC)SetWindowLongPtrW(b,GWLP_WNDPROC,(LONG_PTR)hover);
    clicks=0;
    SendMessageW(b,WM_MOUSEMOVE,0,at);SendMessageW(b,WM_LBUTTONDOWN,MK_LBUTTON,at);SendMessageW(b,WM_LBUTTONUP,0,at);
    ReleaseCapture();DestroyWindow(dialog);
    return clicks;
}
static WNDCLASSW button;
static ATOM WINAPI keep_class(const WNDCLASSW*k){if(!lstrcmpiW(k->lpszClassName,L"Button"))button=*k;return RegisterClassW(k);}
static void hook(HMODULE dll)
{
    BYTE*base=(BYTE*)dll;IMAGE_NT_HEADERS*nt=(void*)(base+((IMAGE_DOS_HEADER*)base)->e_lfanew);
    IMAGE_IMPORT_DESCRIPTOR*d=(void*)(base+nt->OptionalHeader.DataDirectory[1].VirtualAddress);DWORD was;
    void*real=GetProcAddress(GetModuleHandleA("user32"),"RegisterClassW");
    for(;d->Name;d++){void**f=(void**)(base+d->FirstThunk);for(;*f;f++)if(*f==real){VirtualProtect(f,8,PAGE_READWRITE,&was);*f=keep_class;}}
}
int main(int c,char**v)
{
    HMODULE dll=LoadLibraryA(v[1]); void*reg=GetProcAddress(dll,"RegisterClassNameW");hook(dll);if(!reg){printf("no RegisterClassNameW\n");return 1;}((BOOL(WINAPI*)(const WCHAR*))reg)(L"Button"); if(!button.lpfnWndProc){printf("no button class\n");return 1;} button.lpszClassName=L"swlbutton";button.hInstance=GetModuleHandleW(0);RegisterClassW(&button); WNDCLASSW k={0,parent_proc};
    k.lpszClassName=L"swl";RegisterClassW(&k);
    HWND top=CreateWindowW(L"swl",L"top",WS_OVERLAPPEDWINDOW,0,0,300,300,0,0,0,0);
    HWND page=CreateWindowW(L"swl",L"dvePage ScrollView",WS_CHILD|WS_VISIBLE,0,0,300,300,top,0,0,0);
    HWND other=CreateWindowW(L"swl",L"something else",WS_CHILD|WS_VISIBLE,0,0,300,300,top,0,0,0);
    click(page,dll,0,0,0);
    printf("ok=%d ",click(page,dll,4900,BS_OWNERDRAW,1));
    printf("relation=%d ",click(page,dll,2001,BS_OWNERDRAW,1));
    printf("plain=%d ",click(page,dll,2002,BS_OWNERDRAW,0));
    printf("push=%d ",click(page,dll,2003,BS_PUSHBUTTON,0));
    printf("elsewhere=%d\n",click(other,dll,2004,BS_OWNERDRAW,1));
    return 0;
}
