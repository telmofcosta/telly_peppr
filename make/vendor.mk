# Vendored libraries: cimgui and miniaudio, built into vendor/lib as shared
# libraries, plus the targets that check and update their versions. The flags
# that differ by OS (LIB_EXT, SHARED_LIB_FLAGS, MINIAUDIO_SYS_LIBS) come from
# make/<os>.mk.

# --- Vendored cimgui ---
# Built locally from vendor/cimgui (git submodule) into vendor/lib so the
# emulator binary doesn't depend on a system-installed libcimgui. The programs
# find it at run time through the rpath set by RPATH_FLAGS. CIMGUI_LIB and
# MINIAUDIO_LIB are set in the Makefile, before the OS file that uses them.
CIMGUI_DIR = vendor/cimgui

CIMGUI_SOURCES = \
	$(CIMGUI_DIR)/cimgui.cpp \
	$(CIMGUI_DIR)/cimgui_impl.cpp \
	$(CIMGUI_DIR)/imgui/imgui.cpp \
	$(CIMGUI_DIR)/imgui/imgui_draw.cpp \
	$(CIMGUI_DIR)/imgui/imgui_demo.cpp \
	$(CIMGUI_DIR)/imgui/imgui_tables.cpp \
	$(CIMGUI_DIR)/imgui/imgui_widgets.cpp \
	$(CIMGUI_DIR)/imgui/backends/imgui_impl_glfw.cpp \
	$(CIMGUI_DIR)/imgui/backends/imgui_impl_opengl3.cpp \
	vendor/imgui_style_scale.cpp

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

cimgui: $(CIMGUI_LIB)

$(CIMGUI_LIB): $(CIMGUI_SOURCES) $(CIMGUI_DIR)/cimgui.h
	@test -f $(CIMGUI_DIR)/cimgui.cpp || (echo "ERROR: vendor/cimgui not initialized. Run: git submodule update --init --recursive"; exit 1)
	@mkdir -p vendor/lib
	$(CXX) -O2 -fno-exceptions -fno-rtti -fPIC $(SHARED_LIB_FLAGS) \
		$(CIMGUI_DEFINES) $(CIMGUI_INCLUDES) \
		$$(pkg-config --cflags glfw3) \
		$(CIMGUI_SOURCES) \
		-o $@ \
		$$(pkg-config --libs glfw3) $(CIMGUI_SYS_LIBS)

# --- Vendored miniaudio ---
# Single-header miniaudio.h compiled into a shared library via miniaudio_impl.c so
# the Crystal FFI side has a stable C ABI to bind to. ma_glue.c wraps
# device + ring-buffer behind opaque-handle helpers (ma_glue_*).
miniaudio: $(MINIAUDIO_LIB)

$(MINIAUDIO_LIB): vendor/miniaudio_impl.c vendor/ma_glue.c vendor/miniaudio.h
	@mkdir -p vendor/lib
	$(CC) -O2 -fPIC $(SHARED_LIB_FLAGS) \
		vendor/miniaudio_impl.c vendor/ma_glue.c \
		-o $@ \
		$(MINIAUDIO_SYS_LIBS)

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
	@local=$$(git -C vendor/cimgui describe --tags --always 2>/dev/null || echo "not initialized"); \
	echo "    local:    $$local"; \
	upstream=$$(git ls-remote --tags https://github.com/cimgui/cimgui.git 2>/dev/null | \
		awk '{print $$2}' | sed 's|refs/tags/||' | grep -v '\\^{}' | grep 'dock$$' | sort -V | tail -1); \
	if [ -n "$$upstream" ]; then \
		echo "    upstream: $$upstream"; \
		case "$$local" in \
			"$$upstream"|"$$upstream"-*) echo "    status:   up to date" ;; \
			*) echo "    status:   UPDATE AVAILABLE ($$upstream)" ;; \
		esac; \
	else \
		echo "    upstream: (fetch failed — check https://github.com/cimgui/cimgui/commits)"; \
	fi

vendor-update: vendor-update-miniaudio vendor-update-cimgui
	@echo ""
	@echo "Done. Run 'make build' to rebuild."

vendor-update-miniaudio:
	@echo "==> Updating miniaudio"
	@old=$$(awk '/^#define MA_VERSION_MAJOR/{a=$$3} /^#define MA_VERSION_MINOR/{b=$$3} /^#define MA_VERSION_REVISION/{c=$$3} END{printf "%s.%s.%s",a,b,c}' vendor/miniaudio.h); \
	curl -fSL --max-time 30 -o vendor/miniaudio.h https://raw.githubusercontent.com/mackron/miniaudio/master/miniaudio.h; \
	new=$$(awk '/^#define MA_VERSION_MAJOR/{a=$$3} /^#define MA_VERSION_MINOR/{b=$$3} /^#define MA_VERSION_REVISION/{c=$$3} END{printf "%s.%s.%s",a,b,c}' vendor/miniaudio.h); \
	if [ "$$old" = "$$new" ]; then \
		echo "    already at $$new"; \
	else \
		sed -i '' "s/- \*\*Version\*\*: $$old/- **Version**: $$new/" vendor/README.md; \
		echo "    $$old -> $$new"; \
		echo "    vendor/README.md updated"; \
	fi

vendor-update-cimgui:
	@echo "==> Updating cimgui"
	@tag=$$(git ls-remote --tags https://github.com/cimgui/cimgui.git 2>/dev/null | \
		awk '{print $$2}' | sed 's|refs/tags/||' | grep -v '\\^{}' | grep 'dock$$' | sort -V | tail -1); \
	if [ -z "$$tag" ]; then \
		echo "    ERROR: could not fetch upstream tags"; exit 1; \
	fi; \
	old=$$(git -C vendor/cimgui describe --tags --always 2>/dev/null); \
	if echo "$$old" | grep -qE "^$${tag}($$|-)"; then \
		echo "    already at $$tag ($$old)"; \
	else \
		git -C vendor/cimgui fetch --tags origin; \
		git -C vendor/cimgui checkout "$$tag"; \
		git -C vendor/cimgui submodule update --init --recursive; \
		echo "    $$old -> $$tag"; \
	fi
