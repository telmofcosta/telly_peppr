/*
 * Standard handles for the Windows GUI programs.
 *
 * telly-peppr.exe and telly-tunes.exe are linked with -mwindows, so Windows
 * opens no console window when they start from Explorer. Started from a
 * console (cmd, PowerShell), they attach to that console here, so their
 * output and --headless runs still print there.
 *
 * Started without a console, a GUI program has no standard handles, and the
 * Crystal runtime raises IO::Error on the first write to STDOUT or STDERR.
 * The missing handles then go to the NUL device, which discards the output.
 *
 * This runs as a constructor, before the Crystal runtime takes its STDIN,
 * STDOUT and STDERR from GetStdHandle. A standard handle that the parent
 * already set, such as output redirected to a file or a pipe, is kept.
 *
 * Built into vendor/lib/console_win.o on Windows only (make/windows.mk) and
 * linked as an object file, so the linker keeps it although nothing calls it.
 */

#include <windows.h>

static void set_missing_std_handle(DWORD which, const wchar_t *device) {
  HANDLE current = GetStdHandle(which);
  if (current != NULL && current != INVALID_HANDLE_VALUE) return;
  HANDLE handle = CreateFileW(device, GENERIC_READ | GENERIC_WRITE,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                              OPEN_EXISTING, 0, NULL);
  if (handle != INVALID_HANDLE_VALUE) SetStdHandle(which, handle);
}

__attribute__((constructor)) static void set_std_handles(void) {
  int console = AttachConsole(ATTACH_PARENT_PROCESS);
  set_missing_std_handle(STD_INPUT_HANDLE, console ? L"CONIN$" : L"NUL");
  set_missing_std_handle(STD_OUTPUT_HANDLE, console ? L"CONOUT$" : L"NUL");
  set_missing_std_handle(STD_ERROR_HANDLE, console ? L"CONOUT$" : L"NUL");
}
