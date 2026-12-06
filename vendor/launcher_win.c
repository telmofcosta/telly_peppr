/*
 * Launcher at the root of the Windows package.
 *
 * The package keeps the programs and their DLLs in bin/. This launcher sits
 * at the root, next to bin/, and starts bin\<TARGET> with the same arguments,
 * so a file dropped on the launcher or opened with it reaches the program.
 * It finds bin/ from its own path, so the package works wherever it is
 * extracted. The child starts in the launcher's working directory.
 *
 * Started from Explorer, the launcher has no console and no standard handles:
 * it starts the program and exits. Started from a console, or with its
 * standard handles redirected, it passes its handles on and waits for the
 * program, so the program's console_win.c can attach to the console through
 * this process. The launcher then returns the program's exit code.
 *
 * TARGET is the program's file name as a wide string literal, given on the
 * compiler's command line. Built by make/windows.mk, Windows only.
 */

#include <windows.h>

#ifndef TARGET
#error "TARGET must name the program in bin, e.g. -DTARGET='L\"telly-peppr.exe\"'"
#endif

#define PATH_CHARS 32768

/* Skips the first argument of a command line by the rules of
 * CommandLineToArgvW for that argument, then the blanks after it. */
static const wchar_t *skip_program_name(const wchar_t *cmd) {
  if (*cmd == L'"') {
    cmd++;
    while (*cmd && *cmd != L'"') cmd++;
    if (*cmd == L'"') cmd++;
  } else {
    while (*cmd && *cmd != L' ' && *cmd != L'\t') cmd++;
  }
  while (*cmd == L' ' || *cmd == L'\t') cmd++;
  return cmd;
}

static int is_handle(HANDLE handle) {
  return handle != NULL && handle != INVALID_HANDLE_VALUE;
}

static int fail(const wchar_t *path) {
  /* wsprintfW writes at most 1024 characters, so a long path is cut short. */
  wchar_t message[1025];
  wsprintfW(message, L"Cannot start %s (error %lu).", path, GetLastError());
  MessageBoxW(NULL, message, L"Launcher", MB_OK | MB_ICONERROR);
  return 1;
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR cmd_line,
                   int show) {
  (void)instance;
  (void)previous;
  (void)cmd_line;
  (void)show;

  static wchar_t path[PATH_CHARS];
  DWORD length = GetModuleFileNameW(NULL, path, PATH_CHARS);
  if (length == 0 || length >= PATH_CHARS) return fail(L"the program");
  wchar_t *slash = path + length;
  while (slash > path && slash[-1] != L'\\' && slash[-1] != L'/') slash--;
  *slash = L'\0';
  if (lstrlenW(path) + lstrlenW(L"bin\\" TARGET) >= PATH_CHARS)
    return fail(TARGET);
  lstrcatW(path, L"bin\\" TARGET);

  const wchar_t *args = skip_program_name(GetCommandLineW());
  static wchar_t child_cmd[PATH_CHARS * 2];
  if (lstrlenW(path) + lstrlenW(args) + 4 >= PATH_CHARS * 2) return fail(path);
  lstrcpyW(child_cmd, L"\"");
  lstrcatW(child_cmd, path);
  lstrcatW(child_cmd, L"\"");
  if (*args) {
    lstrcatW(child_cmd, L" ");
    lstrcatW(child_cmd, args);
  }

  /* Only the handles the parent gave, read before AttachConsole. */
  HANDLE std_in = GetStdHandle(STD_INPUT_HANDLE);
  HANDLE std_out = GetStdHandle(STD_OUTPUT_HANDLE);
  HANDLE std_err = GetStdHandle(STD_ERROR_HANDLE);
  int handles = is_handle(std_in) || is_handle(std_out) || is_handle(std_err);
  int console = AttachConsole(ATTACH_PARENT_PROCESS);
  int wait = console || handles;

  STARTUPINFOW startup;
  ZeroMemory(&startup, sizeof startup);
  startup.cb = sizeof startup;
  if (handles) {
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdInput = std_in;
    startup.hStdOutput = std_out;
    startup.hStdError = std_err;
  }
  PROCESS_INFORMATION process;
  if (!CreateProcessW(path, child_cmd, NULL, NULL, handles, 0, NULL, NULL,
                      &startup, &process))
    return fail(path);
  CloseHandle(process.hThread);

  DWORD exit_code = 0;
  if (wait) {
    WaitForSingleObject(process.hProcess, INFINITE);
    GetExitCodeProcess(process.hProcess, &exit_code);
  }
  CloseHandle(process.hProcess);
  return (int)exit_code;
}
