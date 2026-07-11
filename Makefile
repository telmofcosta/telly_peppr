.PHONY: all build test spec lint ameba clean deps-check vendor-check format cimgui miniaudio fonts dist bundle-mac bundle-linux bundle-windows

CRYSTAL = crystal
SHARDS  = shards
BIN_DIR = bin
BINARY  = telly-peppr

# All Crystal sources, found recursively. A plain `src/**/*.cr` prerequisite
# only matches two directory levels under make's glob (`**` is not recursive),
# so files in deeper subdirectories (e.g. src/gui/panels/*.cr) would not
# trigger a rebuild. Use find so every source is a prerequisite.
SRC = $(shell find src -name '*.cr')

# --- Vendored cimgui ---
# Built locally from vendor/cimgui (git submodule) into vendor/lib so the
# emulator binary doesn't depend on a Homebrew-installed libcimgui. The
# install_name is set to @rpath/libcimgui.dylib and bin/telly-peppr's rpath
# resolves @loader_path/../vendor/lib at runtime.
CIMGUI_DIR   = vendor/cimgui
CIMGUI_DYLIB = vendor/lib/libcimgui.dylib

CIMGUI_SOURCES = \
	$(CIMGUI_DIR)/cimgui.cpp \
	$(CIMGUI_DIR)/cimgui_impl.cpp \
	$(CIMGUI_DIR)/imgui/imgui.cpp \
	$(CIMGUI_DIR)/imgui/imgui_draw.cpp \
	$(CIMGUI_DIR)/imgui/imgui_demo.cpp \
	$(CIMGUI_DIR)/imgui/imgui_tables.cpp \
	$(CIMGUI_DIR)/imgui/imgui_widgets.cpp \
	$(CIMGUI_DIR)/imgui/backends/imgui_impl_glfw.cpp \
	$(CIMGUI_DIR)/imgui/backends/imgui_impl_opengl3.cpp

# IMGUI_USE_WCHAR32 widens ImWchar to 32-bit so PUA-A glyphs (e.g. Nerd
# Font Material Design icons at U+F0000+) are loadable.
# IMGUI_IMPL_API='extern "C"' forces GLFW/OpenGL3 backend symbols to C
# linkage, matching cimgui_impl.h's declarations.
CIMGUI_DEFINES = \
	-DIMGUI_USE_WCHAR32 \
	-DIMGUI_IMPL_API='extern "C"' \
	-DCIMGUI_USE_GLFW \
	-DCIMGUI_USE_OPENGL3

CIMGUI_INCLUDES = \
	-I$(CIMGUI_DIR) \
	-I$(CIMGUI_DIR)/imgui \
	-I$(CIMGUI_DIR)/imgui/backends

all: test build

cimgui: $(CIMGUI_DYLIB)

$(CIMGUI_DYLIB): $(CIMGUI_SOURCES) $(CIMGUI_DIR)/cimgui.h
	@test -f $(CIMGUI_DIR)/cimgui.cpp || (echo "ERROR: vendor/cimgui not initialized. Run: git submodule update --init --recursive"; exit 1)
	@mkdir -p vendor/lib
	$(CXX) -O2 -fno-exceptions -fno-rtti -fPIC -dynamiclib \
		-install_name @rpath/libcimgui.dylib \
		$(CIMGUI_DEFINES) $(CIMGUI_INCLUDES) \
		$$(pkg-config --cflags glfw3) \
		$(CIMGUI_SOURCES) \
		-o $@ \
		$$(pkg-config --libs glfw3)

# --- Vendored miniaudio ---
# Single-header miniaudio.h compiled into a dylib via miniaudio_impl.c so
# the Crystal FFI side has a stable C ABI to bind to. ma_glue.c wraps
# device + ring-buffer behind opaque-handle helpers (ma_glue_*).
MINIAUDIO_DYLIB = vendor/lib/libminiaudio.dylib

miniaudio: $(MINIAUDIO_DYLIB)

$(MINIAUDIO_DYLIB): vendor/miniaudio_impl.c vendor/ma_glue.c vendor/miniaudio.h
	@mkdir -p vendor/lib
	$(CC) -O2 -fPIC -dynamiclib \
		-install_name @rpath/libminiaudio.dylib \
		vendor/miniaudio_impl.c vendor/ma_glue.c \
		-o $@ \
		-framework CoreAudio -framework CoreFoundation \
		-framework AudioToolbox -framework AudioUnit -lpthread

# --- Vendor version check ---
# Compares local vendored versions against upstream. Requires network access.
vendor-check:
	@echo "==> miniaudio"
	@local=$$(awk '/^#define MA_VERSION_MAJOR/{a=$$3} /^#define MA_VERSION_MINOR/{b=$$3} /^#define MA_VERSION_REVISION/{c=$$3} END{printf "%s.%s.%s",a,b,c}' vendor/miniaudio.h); \
	echo "    local:    $$local"; \
	upstream=$$(curl -sf --max-time 8 https://raw.githubusercontent.com/mackron/miniaudio/master/miniaudio.h | \
		awk '/^#define MA_VERSION_MAJOR/{a=$$3} /^#define MA_VERSION_MINOR/{b=$$3} /^#define MA_VERSION_REVISION/{c=$$3} END{printf "%s.%s.%s",a,b,c}'); \
	if [ -n "$$upstream" ]; then \
		echo "    upstream: $$upstream"; \
		[ "$$local" = "$$upstream" ] && echo "    status:   up to date" || echo "    status:   UPDATE AVAILABLE"; \
	else \
		echo "    upstream: (fetch failed — check https://github.com/mackron/miniaudio/releases)"; \
	fi
	@echo ""
	@echo "==> cimgui"
	@local=$$(git -C vendor/cimgui rev-parse HEAD 2>/dev/null || echo "not initialized"); \
	echo "    local:    $$local"; \
	upstream=$$(git ls-remote https://github.com/cimgui/cimgui.git HEAD 2>/dev/null | awk '{print $$1}'); \
	if [ -n "$$upstream" ]; then \
		echo "    upstream: $$upstream"; \
		[ "$$local" = "$$upstream" ] && echo "    status:   up to date" || echo "    status:   upstream has new commits"; \
	else \
		echo "    upstream: (fetch failed — check https://github.com/cimgui/cimgui/commits)"; \
	fi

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
build: $(BIN_DIR)/$(BINARY) $(BIN_DIR)/fusetest $(BIN_DIR)/zexrunner

$(BIN_DIR)/$(BINARY): telly-peppr.cr $(SRC) $(CIMGUI_DYLIB) $(MINIAUDIO_DYLIB)
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build telly-peppr.cr -o $(BIN_DIR)/$(BINARY) --release \
		--link-flags "-L$(CURDIR)/vendor/lib -rpath @loader_path/../vendor/lib"

$(BIN_DIR)/fusetest: tools/fusetest.cr src/z80.cr src/z80/*.cr
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build tools/fusetest.cr -o $(BIN_DIR)/fusetest --release

$(BIN_DIR)/zexrunner: tools/zexrunner.cr src/z80.cr src/z80/*.cr
	@mkdir -p $(BIN_DIR)
	$(CRYSTAL) build tools/zexrunner.cr -o $(BIN_DIR)/zexrunner --release

# --- Test ---
test: spec

spec:
	$(CRYSTAL) spec

# FUSE and ZEXALL targets - available after Phase 2
fuse: $(BIN_DIR)/fusetest
	$(BIN_DIR)/fusetest assets/tests/fuse

zexdoc: $(BIN_DIR)/zexrunner
	$(BIN_DIR)/zexrunner assets/tests/zexall/zexdoc.com

zexall: $(BIN_DIR)/zexrunner
	$(BIN_DIR)/zexrunner assets/tests/zexall/zexall.com

# Golden-file tests: each spec/escripts/*.escript is run headless and its
# stdout is diffed against the sibling *.expected.json. Regenerate with:
#   bin/telly-peppr --headless --script spec/escripts/foo.escript > spec/escripts/foo.expected.json
golden: $(BIN_DIR)/$(BINARY)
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

MARKDOWN_FILES = *.md docs/**/*.md agents/LLM.md 

lint: $(BIN_DIR)/ameba
	$(CRYSTAL) tool format --check src/ spec/ tools/ tools_dev/
	$(BIN_DIR)/ameba
	$(call require-tool,markdownlint-cli2,markdownlint-cli2 $(MARKDOWN_FILES))
	$(MAKE) -C extras/fonts verify

# --- Run ---
run: deps build $(BIN_DIR)/$(BINARY)
	$(BIN_DIR)/$(BINARY)

# --- Fonts ---
# Regenerate assets/resources/fonts/UI.ttf from the upstream JetBrains Mono Nerd
# Font in extras/fonts/src/, subsetted to exactly the glyphs the UI
# renders. Run after editing src/gui/core/strings.cr or the keycap array
# in src/gui/panels/keyboard_panel.cr. Requires `brew install fonttools`.
fonts:
	$(MAKE) -C extras/fonts all

# --- Bundle / Dist ---
# Assets that are copied into every distribution bundle. Tests and
# escripts are dev-only and excluded.
BUNDLE_ASSETS = assets/resources

APP_NAME = TellyPeppr
APP_BUNDLE = $(BIN_DIR)/$(APP_NAME).app
APP_CONTENTS = $(APP_BUNDLE)/Contents
APP_MACOS = $(APP_CONTENTS)/MacOS
APP_FRAMEWORKS = $(APP_CONTENTS)/Frameworks
APP_RESOURCES = $(APP_CONTENTS)/Resources

DIST_DIR = dist
DIST_NAME = telly-peppr

# `make dist` auto-detects the current OS and delegates to the right
# bundle-* target. Override with `make bundle-linux` etc.
dist: deps
ifeq ($(shell uname -s), Darwin)
	$(MAKE) bundle-mac
else ifeq ($(shell uname -s), Linux)
	$(MAKE) bundle-linux
else
	$(MAKE) bundle-windows
endif

bundle-mac: deps cimgui miniaudio
	@echo "Creating macOS bundle..."
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(APP_MACOS) $(APP_FRAMEWORKS) $(APP_RESOURCES)
	$(CRYSTAL) build telly-peppr.cr -o $(APP_MACOS)/$(BINARY) --release -D mac_bundle \
		--link-flags "-L$(CURDIR)/vendor/lib -rpath @loader_path/../vendor/lib"
	@cp $(CIMGUI_DYLIB) $(APP_FRAMEWORKS)/
	@cp $(MINIAUDIO_DYLIB) $(APP_FRAMEWORKS)/
	@cp -R $(BUNDLE_ASSETS)/. $(APP_RESOURCES)/
	@cp assets/icons/telly_peppr_icon.icns $(APP_RESOURCES)/
	@if pkg-config --exists glfw3; then \
		GLFW_LIB=$$(pkg-config --variable=libdir glfw3)/libglfw.3.dylib; \
		if [ -f "$$GLFW_LIB" ]; then \
			cp "$$GLFW_LIB" $(APP_FRAMEWORKS)/; \
			install_name_tool -id "@executable_path/../Frameworks/libglfw.3.dylib" $(APP_FRAMEWORKS)/libglfw.3.dylib; \
			install_name_tool -change "$$GLFW_LIB" "@executable_path/../Frameworks/libglfw.3.dylib" $(APP_MACOS)/$(BINARY); \
		fi; \
	fi
	@install_name_tool -id "@executable_path/../Frameworks/libcimgui.dylib" $(APP_FRAMEWORKS)/libcimgui.dylib
	@install_name_tool -id "@executable_path/../Frameworks/libminiaudio.dylib" $(APP_FRAMEWORKS)/libminiaudio.dylib
	@install_name_tool -change "@rpath/libcimgui.dylib" "@executable_path/../Frameworks/libcimgui.dylib" $(APP_MACOS)/$(BINARY)
	@install_name_tool -change "@rpath/libminiaudio.dylib" "@executable_path/../Frameworks/libminiaudio.dylib" $(APP_MACOS)/$(BINARY)
	@install_name_tool -add_rpath "@executable_path/../Frameworks" $(APP_MACOS)/$(BINARY) 2>/dev/null || true
	@sed -e 's/@BINARY@/$(BINARY)/g' -e 's/@APP_NAME@/$(APP_NAME)/g' \
		assets/MacOS/Info.plist.in > $(APP_CONTENTS)/Info.plist
	@codesign --force --deep --sign - $(APP_BUNDLE)
	@echo "Bundle created at $(APP_BUNDLE)"

bundle-linux: deps
	@echo "Creating Linux portable bundle..."
	@rm -rf $(DIST_DIR)/$(DIST_NAME)-linux
	@mkdir -p $(DIST_DIR)/$(DIST_NAME)-linux/bin \
	          $(DIST_DIR)/$(DIST_NAME)-linux/lib \
	          $(DIST_DIR)/$(DIST_NAME)-linux/assets
	$(CRYSTAL) build telly-peppr.cr -o $(DIST_DIR)/$(DIST_NAME)-linux/bin/$(BINARY) --release -D portable
	@for d in $(BUNDLE_ASSETS); do \
		cp -R "$$d" $(DIST_DIR)/$(DIST_NAME)-linux/assets/; \
	done
	@echo "Linux bundle created at $(DIST_DIR)/$(DIST_NAME)-linux/"
	@echo "NOTE: copy libcimgui.so and libminiaudio.so into lib/ and"
	@echo "      ensure the binary is linked with -rpath '\$$ORIGIN/../lib'."

bundle-windows: deps
	@echo "Creating Windows portable bundle..."
	@rm -rf $(DIST_DIR)/$(DIST_NAME)-windows
	@mkdir -p $(DIST_DIR)/$(DIST_NAME)-windows/assets
	$(CRYSTAL) build telly-peppr.cr -o $(DIST_DIR)/$(DIST_NAME)-windows/$(BINARY) --release -D portable
	@for d in $(BUNDLE_ASSETS); do \
		cp -R "$$d" $(DIST_DIR)/$(DIST_NAME)-windows/assets/; \
	done
	@echo "Windows bundle created at $(DIST_DIR)/$(DIST_NAME)-windows/"
	@echo "NOTE: copy cimgui.dll, miniaudio.dll and glfw3.dll next to the exe."

# --- Clean ---
clean:
	rm -rf $(BIN_DIR)/ lib/ .shards/ vendor/lib/ $(DIST_DIR)/
	find $(CIMGUI_DIR) -name "*.o" -delete 2>/dev/null || true
