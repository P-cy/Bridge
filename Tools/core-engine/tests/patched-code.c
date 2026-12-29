// Regression test for patches/ntdll-wait-for-patched-code.patch.
//
// One thread keeps patching a page of code the way overlays do: read-write,
// change, execute again. Four others run that code the whole time. Without the
// patch a thread soon runs into the page while it is not executable, and dies.
#include <stdio.h>
#include <windows.h>

__attribute__((section(".hot"), noinline)) LONG WINAPI hot(LONG n) { return n + 1; }
// Called through a volatile pointer, or the compiler leaves the call out.
static LONG (WINAPI *volatile call)(LONG) = hot;
static volatile LONG stop, calls;

static DWORD WINAPI run(void *arg)
{
    while (!stop) { call(1); InterlockedIncrement(&calls); }
    return 0;
}

static LONG WINAPI crashed(EXCEPTION_POINTERS *e)
{
    printf("crashed at %p after %ld calls\n", e->ExceptionRecord->ExceptionAddress, calls);
    fflush(stdout);
    TerminateProcess(GetCurrentProcess(), 1);
    return EXCEPTION_EXECUTE_HANDLER;
}

int main(void)
{
    BYTE *code = (BYTE *)hot;
    DWORD old, start = GetTickCount();
    int patches = 0;

    SetUnhandledExceptionFilter(crashed);
    for (int i = 0; i < 4; i++) CreateThread(0, 0, run, 0, 0, 0);
    while (GetTickCount() - start < 5000)
    {
        if (!VirtualProtect(code, 16, PAGE_READWRITE, &old)) return 2;
        *(volatile BYTE *)code = *code;
        if (!VirtualProtect(code, 16, PAGE_EXECUTE_READ, &old)) return 2;
        FlushInstructionCache(GetCurrentProcess(), code, 16);
        patches++;
        Sleep(1);
    }
    stop = 1;
    printf("ok: %d patches, %ld calls\n", patches, calls);
    return 0;
}
