# Windows, built in an MSYS2 UCRT64 shell with MinGW-w64 (packages: crystal,
# shards, glfw, gcc, pkgconf, make, zip). Shared libraries are .dll files, and
# Windows finds a DLL next to the program that loads it: the development build
# copies the vendored DLLs into bin/, and the package keeps every DLL beside
# the programs.
#
#   bundle-windows  dist/telly-peppr-windows-<arch>/ with both programs, and the
#                   same tree as dist/telly-peppr-windows-<arch>.zip
#
# WIN7=1 makes the Windows 7 build instead, in dist/telly-peppr-windows7-<arch>/:
# -D win7 keeps Crystal's standard library off Windows 8 and 10 functions, and
# src/config/win7_timer.cr asks Windows for a 1 ms timer. The default build
# targets Windows 10. WIN7 applies to bundle-windows only, not to make build.
#
# The tree holds bin/ (both programs, the vendored DLLs, and the DLLs they load
# from the MSYS2 environment: GLFW, the Crystal runtime, the MinGW runtime),
# assets/resources, which -D portable finds at <exe>/../assets/resources, and
# at its root a launcher for each program (TellyPeppr.exe, TellyTunes.exe,
# vendor/launcher_win.c) that starts bin\<program>.exe.
# DLLs that are part of Windows stay with the system.

LIB_EXT = dll
EXE = .exe
SHARED_LIB_FLAGS = -shared
MINIAUDIO_SYS_LIBS =
# Dear ImGui's default IME functions use imm32; MinGW does not take the
# library from the pragma that MSVC reads. cimgui.h marks its own functions
# __declspec(dllexport), and a DLL with any dllexport exports nothing else by
# default, so the GLFW and OpenGL3 backend functions need
# --export-all-symbols to be visible to the programs.
CIMGUI_SYS_LIBS = -limm32 -Wl,--export-all-symbols
RPATH_FLAGS =
PLATFORM_LIBS =
# The compiler and linker are Windows programs: they need C:/... paths, not
# MSYS2's /c/... paths.
VENDOR_LIB_DIR := $(shell cygpath -m '$(CURDIR)')/vendor/lib
RUNTIME_LIBS = $(BIN_DIR)/libcimgui.dll $(BIN_DIR)/libminiaudio.dll
# opengl32.dll exports only OpenGL 1.1; vendor/gl_loader_win.c looks up the
# newer functions from the driver. Linked statically, before opengl32
# (src/gui/bindings/gl.cr).
# -mwindows marks the GUI programs as Windows programs, so Explorer opens no
# console window for them; vendor/console_win.c attaches them to the console
# they were started from, if any. It is linked as an object file because
# nothing calls it, and the linker would leave it out of a library.
GUI_LIBS = vendor/lib/libglloader.a vendor/lib/console_win.o
GUI_LINK_FLAGS = $(VENDOR_LIB_DIR)/console_win.o -mwindows
# Each program's icon, a resource object that windres compiles from
# vendor/<program>_win.rc. The launchers link the same object.
WINDRES ?= windres
PEPPR_LIBS = vendor/lib/telly_peppr_icon.o
PEPPR_LINK_FLAGS = $(VENDOR_LIB_DIR)/telly_peppr_icon.o
TUNES_LIBS = vendor/lib/telly_tunes_icon.o
TUNES_LINK_FLAGS = $(VENDOR_LIB_DIR)/telly_tunes_icon.o

WIN7_FLAGS = $(if $(WIN7),-D win7)
# Crystal's -D win7 code needs NtCurrentTeb, which MinGW-w64 has only as an
# inline function (vendor/nt_current_teb_win7.c).
WIN7_LIBS = $(if $(WIN7),vendor/lib/nt_current_teb_win7.o)
WIN7_LINK_FLAGS = $(if $(WIN7),$(VENDOR_LIB_DIR)/nt_current_teb_win7.o)
WINDOWS_NAME = $(if $(WIN7),windows7,windows)
WINDOWS_ARCH := $(shell uname -m)
WINDOWS_TREE = $(DIST_DIR)/$(DIST_NAME)-$(WINDOWS_NAME)-$(WINDOWS_ARCH)
# The MSYS2 environment's own folder (/ucrt64); its DLLs are the ones to copy.
MSYSTEM_PREFIX ?= /ucrt64

.PHONY: bundle-windows

vendor/lib/libglloader.a: vendor/gl_loader_win.c
	@mkdir -p vendor/lib
	$(CC) -O2 -c vendor/gl_loader_win.c -o vendor/lib/gl_loader_win.o
	$(AR) rcs $@ vendor/lib/gl_loader_win.o
	@rm -f vendor/lib/gl_loader_win.o

vendor/lib/console_win.o: vendor/console_win.c
	@mkdir -p vendor/lib
	$(CC) -O2 -c vendor/console_win.c -o $@

vendor/lib/nt_current_teb_win7.o: vendor/nt_current_teb_win7.c
	@mkdir -p vendor/lib
	$(CC) -O2 -c vendor/nt_current_teb_win7.c -o $@

vendor/lib/%_icon.o: vendor/%_win.rc assets/icons/%_icon.ico
	@mkdir -p vendor/lib
	$(WINDRES) $< -O coff -o $@

$(BIN_DIR)/%.dll: vendor/lib/%.dll
	@mkdir -p $(BIN_DIR)
	cp $< $@

dist: deps
	$(MAKE) bundle-windows

bundle-windows: deps $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(GUI_LIBS) $(PEPPR_LIBS) $(TUNES_LIBS) $(WIN7_LIBS)
	@echo "Creating the Windows bundle..."
	@rm -rf $(WINDOWS_TREE) $(WINDOWS_TREE).zip
	@mkdir -p $(WINDOWS_TREE)/bin $(WINDOWS_TREE)/assets
	$(CRYSTAL) build telly-peppr.cr -o $(WINDOWS_TREE)/bin/$(BINARY)$(EXE) --release -D portable $(WIN7_FLAGS) $(CRASH_LOG_FLAGS) \
		--link-flags "-L$(VENDOR_LIB_DIR) $(GUI_LINK_FLAGS) $(PEPPR_LINK_FLAGS) $(WIN7_LINK_FLAGS)"
	$(CRYSTAL) build telly-tunes.cr -o $(WINDOWS_TREE)/bin/$(TUNES_BINARY)$(EXE) --release -D portable $(WIN7_FLAGS) \
		--link-flags "-L$(VENDOR_LIB_DIR) $(GUI_LINK_FLAGS) $(TUNES_LINK_FLAGS) $(WIN7_LINK_FLAGS)"
	$(CC) -O2 -mwindows '-DTARGET=L"$(BINARY)$(EXE)"' vendor/launcher_win.c $(PEPPR_LIBS) \
		-luser32 -o $(WINDOWS_TREE)/TellyPeppr$(EXE)
	$(CC) -O2 -mwindows '-DTARGET=L"$(TUNES_BINARY)$(EXE)"' vendor/launcher_win.c $(TUNES_LIBS) \
		-luser32 -o $(WINDOWS_TREE)/TellyTunes$(EXE)
	@cp $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(WINDOWS_TREE)/bin/
	@for DLL in $$(ldd $(WINDOWS_TREE)/bin/*$(EXE) $(WINDOWS_TREE)/bin/*.dll \
			| awk '{ print $$3 }' | grep -i '^$(MSYSTEM_PREFIX)/' | sort -u); do \
		cp "$$DLL" $(WINDOWS_TREE)/bin/ || exit 1; \
	done
	@cp -R $(BUNDLE_ASSETS) $(WINDOWS_TREE)/assets/
	@cd $(DIST_DIR) && zip -qr $(notdir $(WINDOWS_TREE)).zip $(notdir $(WINDOWS_TREE))
	@echo "Windows bundle created at $(WINDOWS_TREE)/ and $(WINDOWS_TREE).zip"
