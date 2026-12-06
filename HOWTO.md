# How to Compile and Run the Emulator

This guide explains how to compile and run the emulator on macOS, Linux, and Windows.

The emulator is written in [Crystal](https://crystal-lang.org/) and relies on a few external libraries:

* **GLFW**: Used for window creation, OpenGL context management, and input handling.
* **cimgui** (vendored): The C API for Dear ImGui, used for the graphical user interface panels.
* **miniaudio** (vendored): A single-header library used for audio output.

---

## macOS

macOS is the primary development environment for this project, so the `Makefile` handles almost everything for you.

### 1. Install System Dependencies (macOS)

You will need the Crystal compiler and GLFW installed on your system. Using Homebrew:

```bash
brew install crystal glfw
```

### 2. Fetch Vendored Submodules (macOS)

The `cimgui` source code is included as a git submodule.

```bash
git submodule update --init --recursive
```

### 3. Build and Run (macOS)

The `Makefile` will compile the vendored C libraries (`cimgui` and `miniaudio`) into
dynamic libraries (`.dylib`), install Crystal dependencies (shards), and compile the emulator.

```bash
make deps
make build
make run48
```

*(You can also run specific machines like `make run128`, `make runplus2`, etc.)*

---

## Linux

Linux compilation is very similar to macOS, but you need to install the dependencies using your distribution's package manager.

### 1. Install System Dependencies (Linux)

For Debian/Ubuntu-based distributions:

```bash
# You may need to add the official Crystal repository first. See: https://crystal-lang.org/install/
sudo apt install crystal build-essential pkg-config libglfw3-dev libgl-dev
```

### 2. Fetch Vendored Submodules (Linux)

```bash
git submodule update --init --recursive
```

### 3. Build and Run (Linux)

The `Makefile` builds the vendored C libraries as `.so` files in `vendor/lib` and the Crystal binaries
in `bin/`, which find the libraries through an rpath.

```bash
make deps
make build
make run48
```

### 4. Packages (Linux)

```bash
sudo apt install patchelf          # for both targets
make bundle-linux                  # dist/telly-peppr-linux-<arch>/ and its .tar.gz
make appimage LINUXDEPLOY=/path/to/linuxdeploy-<arch>.AppImage
```

`make bundle-linux` puts both programs in `bin/`, the vendored libraries with GLFW and the Crystal
runtime libraries in `lib/`, and the resources in `assets/resources`. `make appimage` makes
`dist/TellyPeppr-<arch>.AppImage` and `dist/TellyTunes-<arch>.AppImage` from that tree with
[linuxdeploy](https://github.com/linuxdeploy/linuxdeploy). Without FUSE (in a container, for example),
set `APPIMAGE_EXTRACT_AND_RUN=1`. A build runs on Linux systems with the same or a newer C library than
the one it was built on.

---

## Windows

The build runs in an **MSYS2 UCRT64** shell (MinGW-w64), which provides GCC, `pkg-config`, GLFW
and the Crystal compiler. Install MSYS2 from <https://www.msys2.org/> and open the "MSYS2 UCRT64"
shell.

### 1. Install System Dependencies (Windows)

```bash
pacman -S make zip git \
  mingw-w64-ucrt-x86_64-crystal mingw-w64-ucrt-x86_64-shards \
  mingw-w64-ucrt-x86_64-glfw mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-pkgconf
```

### 2. Fetch Vendored Submodules (Windows)

```bash
git submodule update --init --recursive
```

### 3. Build and Run (Windows)

The `Makefile` builds the vendored C libraries as `.dll` files in `vendor/lib`, copies them into
`bin/` (Windows finds a DLL next to the program that loads it) and builds `bin/telly-peppr.exe`
and `bin/telly-tunes.exe`. Run them from the same shell, where GLFW and the Crystal runtime DLLs
are on the `PATH`.

```bash
make deps
make build
bin/telly-peppr --machine 48k
```

### 4. Package (Windows)

```bash
make bundle-windows                # dist/telly-peppr-windows-<arch>/ and its .zip
make bundle-windows WIN7=1         # dist/telly-peppr-windows7-<arch>/ and its .zip
```

The package puts both programs in `bin\` with every DLL they load from MSYS2 (GLFW, the Crystal
runtime, the MinGW runtime) and the resources in `assets\resources`, so it runs outside MSYS2:
unzip it and run `TellyPeppr.exe` or `TellyTunes.exe` at its root. These two launchers start
`bin\telly-peppr.exe` and `bin\telly-tunes.exe` with the same arguments, so a file dropped on a
launcher opens in the program. The programs and their launchers carry the program icons.
Started from a console, a launcher waits for its program and returns its exit code.

Both programs are Windows GUI programs, so Explorer opens no console window for them. Started from
a console, they print their output there. At an interactive `cmd` or PowerShell prompt the shell
does not wait for a GUI program, so the prompt comes back at once and the output appears after it;
`start /wait bin\telly-peppr.exe ...` in `cmd` waits for the program to end. The MSYS2 shell waits
as usual.

The default package needs Windows 10 or later. `WIN7=1` builds the package for Windows 7. It
compiles both programs with `-D win7`, which keeps Crystal's standard library off functions that
Windows 7 does not have. It also asks Windows for a 1 ms timer while a program runs
(`src/config/win7_timer.cr`), because Windows 7 rounds the program's sleeps to ~15.6 ms
otherwise. On Windows 7 the programs need:

* the Universal C Runtime, from Windows Update KB2999226;
* a graphics driver with OpenGL 3.2.

The Windows 7 package copies the same MSYS2 DLLs as the default one. MSYS2 no longer supports
Windows 7, so whether every DLL loads there is not yet checked.

---

## 🎮 Running Specific Machines and Tapes

Once built, you can run the emulator manually and pass specific machines and games.

```bash
# Boot into 48K BASIC
bin/telly-peppr --machine 48k

# Boot into 128K menu and load a tape file
bin/telly-peppr --machine 128k "path/to/game.tap"

# Boot a Pentagon 128 with a TR-DOS disk image
bin/telly-peppr --machine pentagon "path/to/disk.trd"
```
