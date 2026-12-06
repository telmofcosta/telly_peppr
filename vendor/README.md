# vendor/

Vendored dependencies. None of these are managed by Shards.

---

## cimgui (git submodule)

- **What**: C bindings for [Dear ImGui](https://github.com/ocornut/imgui), used for all
  debug and control panels.
- **Source**: https://github.com/cimgui/cimgui
- **License**: MIT
- **Built with**: `IMGUI_USE_WCHAR32`, `CIMGUI_USE_GLFW`, `CIMGUI_USE_OPENGL3`
- **Output**: `vendor/lib/libcimgui.dylib` / `.so` / `.dll` depending on platform
  (produced by `make build`)

To update to the latest `*dock` tag:

```bash
make vendor-update-cimgui
make build
# test the UI — widget behaviour can shift between ImGui versions
```

---

## miniaudio (single-header)

- **What**: Cross-platform audio library used for beeper, tape, and AY mixing.
- **Version**: 0.11.25
- **Source**: https://github.com/mackron/miniaudio
- **License**: MIT-0 / CC0 (public domain)
- **Files**:
  - `miniaudio.h` — upstream single-header library (do not edit)
  - `miniaudio_impl.c` — implementation translation unit (`#define MINIAUDIO_IMPLEMENTATION`)
  - `ma_glue.c` — project-specific wrapper: exposes `ma_device` + `ma_pcm_rb` behind
    opaque-handle helpers (`ma_glue_*`) so Crystal bindings stay simple
- **Output**: `vendor/lib/libminiaudio.dylib` / `.so` / `.dll` depending on platform
  (produced by `make build`)

To check whether an update is available:

```bash
make vendor-check
```

To update (downloads latest header and patches the version in this file):

```bash
make vendor-update-miniaudio
make build
```

`ma_glue.c` and `miniaudio_impl.c` are project files — they evolve with the codebase,
not with the upstream library.

---

## gl_loader_win.c (project file, Windows only)

- **What**: the OpenGL functions newer than 1.1 that `src/gui/bindings/gl.cr`
  declares. On Windows, `opengl32.dll` exports only OpenGL 1.1, and the newer
  functions come from the graphics driver through `wglGetProcAddress`. Each
  function here looks up the driver's function on its first call, so the
  Crystal bindings are the same on every OS.
- **Output**: `vendor/lib/libglloader.a`, a static library linked before
  `opengl32` (built by `make/windows.mk`)

A function added to `gl.cr` that is newer than OpenGL 1.1 needs a matching
line in this file, or the Windows build fails to link.

---

## console_win.c (project file, Windows only)

- **What**: the standard handles of the two GUI programs, which are linked with
  `-mwindows` so that Explorer opens no console window for them. Started from a
  console, a program attaches to it and prints there; started without one, its
  missing handles go to the `NUL` device, because the Crystal runtime raises an
  error when it writes to a handle that does not exist. Handles the parent set,
  such as a redirection to a file, are kept. It runs as a constructor, before
  the Crystal runtime reads the handles.
- **Output**: `vendor/lib/console_win.o`, linked as an object file (built by
  `make/windows.mk`)

---

## imgui_style_scale.cpp (project file)

- **What**: `telly_style_scale(scale)`, which sets the interface size of both
  programs (`src/gui/core/ui_scale.cr`): Dear ImGui's dark style with every
  size times the scale, and the text at the scale through
  `style.FontScaleMain`. It starts from a fresh style each time, because
  `ImGuiStyle::ScaleAllSizes` rounds sizes down and would drift if applied to
  the current style again and again.
- **Output**: compiled into `libcimgui` with the cimgui sources
  (`make/vendor.mk`) and exported with C linkage

---

## launcher_win.c (project file, Windows only)

- **What**: the launchers at the root of the Windows package, `TellyPeppr.exe`
  and `TellyTunes.exe`. Each finds `bin\` next to itself, starts the program
  there with the same arguments and exits. Started from a console, or with its
  standard handles redirected, it passes the handles on and waits for the
  program, so the program can attach to that console; it then returns the
  program's exit code. The program's file name comes from `-DTARGET`.
- **Output**: `TellyPeppr.exe` and `TellyTunes.exe` in the package (built by
  `make bundle-windows`)

---

## nt_current_teb_win7.c (project file, Windows 7 build only)

- **What**: `NtCurrentTeb`, which Crystal's standard library calls with
  `-D win7` to find a thread's stack, and which MinGW-w64 has only as an inline
  function in `winnt.h`, so the Windows 7 build would not link without it. It
  reads the thread's TEB address from `GS:0x30` (`NT_TIB.Self`), as
  MinGW-w64's `winnt.h` does on x86_64.
- **Output**: `vendor/lib/nt_current_teb_win7.o`, linked as an object file into
  both programs only by `make bundle-windows WIN7=1` (`make/windows.mk`)

---

## telly_peppr_win.rc, telly_tunes_win.rc (project files, Windows only)

- **What**: the icon of each program, from `assets/icons/<program>_icon.ico`.
  The program and its launcher link the same resource object.
- **Output**: `vendor/lib/telly_peppr_icon.o` and
  `vendor/lib/telly_tunes_icon.o`, compiled by `windres` (built by
  `make/windows.mk`)
