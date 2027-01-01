/* Eight threads call FlushProcessWriteBuffers at the same time for four seconds. Prints "threads=N of 8 calls=M";
 * fewer than 8 means that the others are stuck in it. */
#include <windows.h>
#include <stdio.h>

static volatile LONG finished, calls;

static DWORD WINAPI work( void *end )
{
    while ((LONG)(GetTickCount() - (DWORD)(DWORD_PTR)end) < 0) { FlushProcessWriteBuffers(); InterlockedIncrement( &calls ); }
    InterlockedIncrement( &finished );
    return 0;
}

int main(void)
{
    DWORD end = GetTickCount() + 4000;
    HANDLE threads[8];
    int i;
    for (i = 0; i < 8; i++) threads[i] = CreateThread( NULL, 0, work, (void *)(DWORD_PTR)end, 0, NULL );
    WaitForMultipleObjects( 8, threads, TRUE, 9000 );
    printf( "threads=%ld of 8 calls=%ld swlflush=%d\n", finished, calls, GetModuleHandleA( "swlflush.dll" ) != NULL );
    fflush( stdout );
    TerminateProcess( GetCurrentProcess(), finished != 8 );
    return 1;
}
