/* Stands in for Steam's steamwebhelper.exe inside a bottle.
 *
 * Why: Steam draws its windows with Chromium. Chromium normally renders in a
 * separate "GPU process" and paints into a window owned by the main process.
 * Wine's macOS driver cannot paint into another process's window, so every
 * Steam window stays black. The Chromium switch --in-process-gpu keeps the
 * renderer inside the main process, and Steam has no option that passes it.
 *
 * What: starts the real helper (renamed steamwebhelper_real.exe, next to this
 * file) with that switch appended, waits for it, and returns its exit code.
 * Only the main browser process goes through here; Chromium starts its child
 * processes (--type=...) from the real executable directly.
 *
 * Build: Tools/webhelper-wrapper/build.sh
 */
#include <windows.h>

#define REAL_NAME L"steamwebhelper_real.exe"
/* --in-process-gpu --disable-gpu-compositing --use-gl=angle --use-angle=swiftshader:
 * Chromium's default D3D11 GPU path hangs before any window appears, while
 * --use-angle=vulkan leaves the Steam Store page black and renders hover/context
 * popup menus as solid white or black boxes under MoltenVK. Software compositing
 * via ANGLE SwiftShader renders Store, Library, and popup menus cleanly; during
 * actual gameplay, Bridge launches Steam with -silent -nofriendsui and throttles
 * steamwebhelper to background QoS so this costs zero FPS in games. */
#define EXTRA_SWITCHES L" --in-process-gpu --disable-gpu-compositing --use-gl=angle --use-angle=swiftshader"

/* Returns the command line after the program name. */
static const wchar_t *skip_program(const wchar_t *cmd)
{
    if (*cmd == L'"') { cmd++; while (*cmd && *cmd != L'"') cmd++; if (*cmd) cmd++; }
    else while (*cmd && *cmd != L' ' && *cmd != L'\t') cmd++;
    return cmd;
}

int wmain(void)
{
    wchar_t self[MAX_PATH];
    DWORD len = GetModuleFileNameW(NULL, self, MAX_PATH);
    if (!len || len >= MAX_PATH) return 1;
    while (len && self[len - 1] != L'\\') len--;
    if (!len) return 1;
    self[len] = 0;

    const wchar_t *args = skip_program(GetCommandLineW());
    SIZE_T size = lstrlenW(self) + lstrlenW(REAL_NAME) + lstrlenW(args) + lstrlenW(EXTRA_SWITCHES) + 16;
    wchar_t *cmd = HeapAlloc(GetProcessHeap(), 0, size * sizeof(wchar_t));
    if (!cmd) return 1;
    lstrcpyW(cmd, L"\"");
    lstrcatW(cmd, self);
    lstrcatW(cmd, REAL_NAME L"\"");
    lstrcatW(cmd, args);
    lstrcatW(cmd, EXTRA_SWITCHES);

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    GetStartupInfoW(&si);
    if (!CreateProcessW(NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)) return 1;
    WaitForSingleObject(pi.hProcess, INFINITE);
    GetExitCodeProcess(pi.hProcess, &code);
    return (int)code;
}
