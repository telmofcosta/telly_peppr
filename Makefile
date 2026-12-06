.PHONY: all build tunes tunes-debug test spec lint ameba clean deps-check vendor-check vendor-update vendor-update-miniaudio vendor-update-cimgui format cimgui miniaudio fonts dist

CRYSTAL = crystal

# CRASH_LOG=1 compiles the crash log (src/config/crash_log.cr) into telly-peppr. Off by default, so
# release builds leave it out. make only rebuilds bin/telly-peppr when a source changes, so add -B
# (or make clean) when switching the flag on or off.
CRASH_LOG_FLAGS = $(if $(CRASH_LOG),-D crash_log)
SHARDS  = shards
BIN_DIR = bin
BINARY  = telly-peppr
TUNES_BINARY = telly-tunes

# All Crystal sources, found recursively. A plain `src/**/*.cr` prerequisite
# only matches two directory levels under make's glob (`**` is not recursive),
# so files in deeper subdirectories (e.g. src/gui/panels/*.cr) would not
# trigger a rebuild. Use find so every source is a prerequisite.
# src/tunes (the Telly Tunes player) is not part of the emulator binary, so
# editing it does not rebuild telly-peppr; TUNES_SRC covers all of src.
SRC = $(shell find src -name '*.cr' -not -path 'src/tunes/*' -not -name 'tunes.cr')
TUNES_SRC = $(shell find src -name '*.cr')

# Per-OS settings and packaging live in make/: make/macos.mk, make/linux.mk
# and make/windows.mk each set LIB_EXT, SHARED_LIB_FLAGS, MINIAUDIO_SYS_LIBS,
# RPATH_FLAGS and PLATFORM_LIBS, and define `dist` and their bundle targets.
# make/vendor.mk builds the vendored libraries with those settings.
UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  OS_MK = make/macos.mk
else ifeq ($(UNAME_S),Linux)
  OS_MK = make/linux.mk
else
  OS_MK = make/windows.mk
endif

# Assets that are copied into every distribution bundle. Tests and
# escripts are dev-only and excluded.
BUNDLE_ASSETS = assets/resources
DIST_DIR = dist
DIST_NAME = telly-peppr

all: test build

# The vendored libraries, by the OS's extension (LIB_EXT is set in $(OS_MK)).
CIMGUI_LIB    = vendor/lib/libcimgui.$(LIB_EXT)
MINIAUDIO_LIB = vendor/lib/libminiaudio.$(LIB_EXT)

include $(OS_MK)
include make/vendor.mk

# Defaults for what only some OS files set: the programs' file extension, the
# vendored libraries' folder as the compiler and linker see it, files the
# GUI programs need next to them to run from bin/, files the GUI programs
# link that are built first, and extra link flags for the GUI programs.
# PEPPR_* and TUNES_* are the same for one program only (its icon on Windows).
EXE ?=
VENDOR_LIB_DIR ?= $(CURDIR)/vendor/lib
RUNTIME_LIBS ?=
GUI_LIBS ?=
GUI_LINK_FLAGS ?=
PEPPR_LIBS ?=
PEPPR_LINK_FLAGS ?=
TUNES_LIBS ?=
TUNES_LINK_FLAGS ?=

# --- Dependencies ---
deps:
	$(SHARDS) install

deps-check:
	@command -v crystal >/dev/null 2>&1 || (echo "ERROR: crystal not found. Install via: brew install crystal"; exit 1)
	@command -v shards >/dev/null 2>&1 || (echo "ERROR: shards not found (bundled with crystal)"; exit 1)
	@pkg-config --exists glfw3 2>/dev/null || (echo "ERROR: glfw3 not found. Install via: brew install glfw"; exit 1)
	@test -f $(CIMGUI_DIR)/cimgui.cpp || (echo "ERROR: cimgui submodule not initialized. Run: git submodule update --init --recursive"; exit 1)
	@echo "crystal:  $$(crystal version | head -1)"
	@echo "glfw3:    $$(pkg-config --modversion glfw3)"
	@echo "All dependencies OK."

# --- Build ---
build: $(BIN_DIR)/$(BINARY)$(EXE) $(BIN_DIR)/fusetest$(EXE) $(BIN_DIR)/zexrunner$(EXE) $(BIN_DIR)/$(TUNES_BINARY)$(EXE)

tunes: $(BIN_DIR)/$(TUNES_BINARY)$(EXE)

$(BIN_DIR)/$(TUNES_BINARY)$(EXE): telly-tunes.cr $(TUNES_SRC) $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(PLATFORM_LIBS) $(GUI_LIBS) $(TUNES_LIBS) $(RUNTIME_LIBS)
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build telly-tunes.cr -o $(BIN_DIR)/$(TUNES_BINARY)$(EXE) --release \
		--link-flags "-L$(VENDOR_LIB_DIR) $(RPATH_FLAGS) $(GUI_LINK_FLAGS) $(TUNES_LINK_FLAGS)"

# The same program with full debug info, in its own file so `make tunes` stays as it was. A crash
# trace names functions and offsets only; tools/crashline.sh turns a frame into a source line.
tunes-debug: $(BIN_DIR)/$(TUNES_BINARY)-debug$(EXE)

$(BIN_DIR)/$(TUNES_BINARY)-debug$(EXE): telly-tunes.cr $(TUNES_SRC) $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(PLATFORM_LIBS) $(GUI_LIBS) $(TUNES_LIBS) $(RUNTIME_LIBS)
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build telly-tunes.cr -o $(BIN_DIR)/$(TUNES_BINARY)-debug$(EXE) --release -d \
		--link-flags "-L$(VENDOR_LIB_DIR) $(RPATH_FLAGS) $(GUI_LINK_FLAGS) $(TUNES_LINK_FLAGS)"

$(BIN_DIR)/$(BINARY)$(EXE): telly-peppr.cr $(SRC) $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(PLATFORM_LIBS) $(GUI_LIBS) $(PEPPR_LIBS) $(RUNTIME_LIBS)
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build telly-peppr.cr -o $(BIN_DIR)/$(BINARY)$(EXE) --release $(CRASH_LOG_FLAGS) \
		--link-flags "-L$(VENDOR_LIB_DIR) $(RPATH_FLAGS) $(GUI_LINK_FLAGS) $(PEPPR_LINK_FLAGS)"

$(BIN_DIR)/fusetest$(EXE): tools/fusetest.cr src/z80.cr src/z80/*.cr
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build tools/fusetest.cr -o $(BIN_DIR)/fusetest$(EXE) --release

$(BIN_DIR)/zexrunner$(EXE): tools/zexrunner.cr src/z80.cr src/z80/*.cr
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build tools/zexrunner.cr -o $(BIN_DIR)/zexrunner$(EXE) --release

# --- Test ---
test: spec

# The shard's specs run on their own, as they would for a package of its own: in one process
# the shard would be loaded twice, from shards/lha and again through lib/lha.
spec:
	$(CRYSTAL) spec spec
	$(CRYSTAL) spec shards/lha/spec

# FUSE and ZEXALL targets - available after Phase 2
fuse: $(BIN_DIR)/fusetest$(EXE)
	$(BIN_DIR)/fusetest assets/tests/fuse

zexdoc: $(BIN_DIR)/zexrunner$(EXE)
	$(BIN_DIR)/zexrunner assets/tests/zexall/zexdoc.com

zexall: $(BIN_DIR)/zexrunner$(EXE)
	$(BIN_DIR)/zexrunner assets/tests/zexall/zexall.com

# Golden-file tests: each spec/escripts/*.escript is run headless and its
# stdout is diffed against the sibling *.expected.json. Regenerate with:
#   bin/telly-peppr --headless --script spec/escripts/foo.escript > spec/escripts/foo.expected.json
golden: $(BIN_DIR)/$(BINARY)$(EXE)
	@fail=0; total=0; \
	for s in spec/escripts/*.escript; do \
		expected="$${s%.escript}.expected.json"; \
		total=$$((total+1)); \
		if [ ! -f "$$expected" ]; then \
			echo "MISSING $$expected" >&2; fail=$$((fail+1)); continue; \
		fi; \
		if ! $(BIN_DIR)/$(BINARY) --headless --script "$$s" 2>/dev/null | diff -u "$$expected" -; then \
			echo "FAIL    $$s" >&2; fail=$$((fail+1)); \
		else \
			echo "ok      $$s"; \
		fi; \
	done; \
	echo "$$((total-fail))/$$total golden tests passed"; \
	[ $$fail -eq 0 ]

# --- Lint ---
format:
	$(CRYSTAL) tool format src/ spec/ tools/ tools_dev/

# Run a command if the tool is installed, warn otherwise.
define require-tool
	@if command -v $(1) >/dev/null 2>&1; then \
		$(2); \
	else \
		echo "Warning: $(1) not found, skipping"; \
	fi
endef

ameba: $(BIN_DIR)/ameba
	$(BIN_DIR)/ameba

$(BIN_DIR)/ameba:
	$(SHARDS) install

# `documentation/**/*.md` was read by the shell as `documentation/*/*.md`, so documentation/*.md and deeper folders
# (documentation/file_formats/ay_music/) were never linted. The levels are listed one by one and quoted so
# markdownlint-cli2 expands them.
MARKDOWN_FILES = '*.md' 'documentation/*.md' 'documentation/*/*.md' 'documentation/*/*/*.md' agents/LLM.md

lint: $(BIN_DIR)/ameba
	$(CRYSTAL) tool format --check src/ spec/ shards/ tools/ tools_dev/
	$(BIN_DIR)/ameba
	$(call require-tool,markdownlint-cli2,markdownlint-cli2 $(MARKDOWN_FILES))
	$(MAKE) -C extras/fonts verify

# --- Run ---
run: deps build $(BIN_DIR)/$(BINARY)$(EXE)
	$(BIN_DIR)/$(BINARY)

# --- Fonts ---
# Regenerate assets/resources/fonts/UI.ttf from the upstream JetBrains Mono Nerd
# Font in extras/fonts/src/, subsetted to exactly the glyphs the UI
# renders. Run after editing src/gui/core/strings.cr or the keycap array
# in src/gui/panels/keyboard_panel.cr. Requires `brew install fonttools`.
fonts:
	$(MAKE) -C extras/fonts all

# --- Clean ---
clean:
	rm -rf $(BIN_DIR)/ lib/ .shards/ vendor/lib/ $(DIST_DIR)/
	find $(CIMGUI_DIR) -name "*.o" -delete 2>/dev/null || true
