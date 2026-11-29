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

The `Makefile` has no Windows build yet (`make/windows.mk` only sketches the bundle), so compiling on
Windows requires a few manual steps.

We recommend using **MSYS2 (MinGW64)** as it provides the GCC/G++ compilers, `pkg-config`, and a Windows port of the Crystal compiler.

### 1. Install System Dependencies (Windows)

Inside your MSYS2/MinGW environment, make sure you have installed:

* `crystal`
* `mingw-w64-x86_64-gcc`
* `mingw-w64-x86_64-glfw`
* `mingw-w64-x86_64-pkg-config`

### 2. Fetch Vendored Submodules and Shards

```bash
git submodule update --init --recursive
shards install
```

### 3. Compile the Vendored C Libraries Manually

First, create the library output directory:

```bash
mkdir -p vendor/lib
```

**Compile `cimgui.dll`:**

```bash
g++ -O2 -fno-exceptions -fno-rtti -shared \
    -DIMGUI_USE_WCHAR32 -DIMGUI_IMPL_API='extern "C"' \
    -DCIMGUI_USE_GLFW -DCIMGUI_USE_OPENGL3 \
    -Ivendor/cimgui -Ivendor/cimgui/imgui -Ivendor/cimgui/imgui/backends \
    $(pkg-config --cflags glfw3) \
    vendor/cimgui/cimgui.cpp vendor/cimgui/cimgui_impl.cpp vendor/cimgui/imgui/imgui.cpp \
    vendor/cimgui/imgui/imgui_draw.cpp vendor/cimgui/imgui/imgui_demo.cpp \
    vendor/cimgui/imgui/imgui_tables.cpp vendor/cimgui/imgui/imgui_widgets.cpp \
    vendor/cimgui/imgui/backends/imgui_impl_glfw.cpp \
    vendor/cimgui/imgui/backends/imgui_impl_opengl3.cpp \
    -o vendor/lib/cimgui.dll \
    $(pkg-config --libs glfw3)
```

**Compile `miniaudio.dll`:**

```bash
gcc -O2 -shared vendor/miniaudio_impl.c vendor/ma_glue.c -o vendor/lib/miniaudio.dll -lpthread
```

### 4. Compile the Emulator

```bash
mkdir -p bin
crystal build telly-peppr.cr -o bin/telly-peppr.exe --release
```

### 5. Running on Windows

To run the emulator, Windows needs to be able to find the dynamic libraries.
Copy the generated `cimgui.dll` and `miniaudio.dll` from `vendor/lib/` to your
`bin/` directory (alongside `emulator.exe`). You may also need to ensure
`glfw3.dll` is available in that same directory or in your system path.

Then, launch it:

```cmd
cd bin
telly-peppr.exe --machine 48k
```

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
