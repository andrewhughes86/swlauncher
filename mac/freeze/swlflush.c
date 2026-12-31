/* FlushProcessWriteBuffers, one thread at a time.
 *
 * Wine on a Mac does it by reading the registers of every thread (thread_get_state). For a translated program,
 * Rosetta holds a lock meanwhile and waits until the other thread answers. If that thread is just calling the same
 * function, it waits for the lock and never answers: both stay there, and soon the whole program. SOLIDWORKS froze
 * with six threads in it. kernel32.dll and kernelbase.dll pass the call on to here (flush.py). */
#include <windows.h>
#include <winternl.h>

NTSTATUS NTAPI NtFlushProcessWriteBuffers(void);
NTSTATUS NTAPI NtDelayExecution( BOOLEAN alertable, const LARGE_INTEGER *time );

static volatile LONG busy, begun, done;

__declspec(dllexport) void WINAPI Flush(void)
{
    LONG mine = InterlockedCompareExchange( &begun, 0, 0 );
    LARGE_INTEGER pause;
    int i;

    for (i = 0; i < 2000; i++)
    {
        /* one that began after this call did the work for it too */
        if (InterlockedCompareExchange( &done, 0, 0 ) - mine > 0) return;
        if (!InterlockedCompareExchange( &busy, 1, 0 ))
        {
            LONG number = InterlockedIncrement( &begun );
            NtFlushProcessWriteBuffers();
            InterlockedExchange( &done, number );
            InterlockedExchange( &busy, 0 );
            return;
        }
        pause.QuadPart = i < 20 ? 0 : -10000; /* 1 ms */
        NtDelayExecution( FALSE, &pause );
    }
    /* After two seconds every processor has long written its buffers. Never wait forever. */
}

BOOL WINAPI DllMainCRTStartup( HINSTANCE module, DWORD reason, void *reserved ) { return TRUE; }
