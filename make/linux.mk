# Linux: shared libraries are .so files. The development build finds them in
# vendor/lib through an absolute rpath; the packages use $ORIGIN instead.
#
#   bundle-linux  dist/telly-peppr-linux-<arch>/ with both programs, and the same
#                 tree as dist/telly-peppr-linux-<arch>.tar.gz
#   appimage      dist/TellyPeppr-<arch>.AppImage and dist/TellyTunes-<arch>.AppImage,
#                 made from that tree with linuxdeploy (LINUXDEPLOY names it)
#
# The tree holds bin/ (both programs), lib/ (the vendored libraries, plus GLFW
# and the Crystal runtime libraries the programs link) and assets/resources,
# which -D portable finds at <exe>/../assets/resources. OpenGL and the C
# library stay with the system.

LIB_EXT = so
SHARED_LIB_FLAGS = -shared -Wl,-soname,$(notdir $@)
MINIAUDIO_SYS_LIBS = -ldl -lpthread -lm
RPATH_FLAGS = -Wl,-rpath,$(CURDIR)/vendor/lib
PLATFORM_LIBS =

LINUX_ARCH := $(shell uname -m)
LINUX_TREE = $(DIST_DIR)/$(DIST_NAME)-linux-$(LINUX_ARCH)
LINUXDEPLOY ?= linuxdeploy
# The AppImage recipe runs in $(DIST_DIR), so a path is made absolute; a bare
# command name is looked up on PATH as it is.
LINUXDEPLOY_CMD = $(if $(findstring /,$(LINUXDEPLOY)),$(abspath $(LINUXDEPLOY)),$(LINUXDEPLOY))

# Libraries copied into lib/ when the programs or libcimgui link them: GLFW and
# the Crystal runtime (bdw-gc, pcre2, libevent). The rest come with any Linux
# desktop, and linuxdeploy leaves out the same ones.
LINUX_BUNDLED_LIBS = libglfw|libgc\.so|libpcre2|libevent

.PHONY: bundle-linux appimage

dist: deps
	$(MAKE) bundle-linux

bundle-linux: deps $(CIMGUI_LIB) $(MINIAUDIO_LIB)
	@echo "Creating the Linux bundle..."
	@rm -rf $(LINUX_TREE) $(LINUX_TREE).tar.gz
	@mkdir -p $(LINUX_TREE)/bin $(LINUX_TREE)/lib $(LINUX_TREE)/assets
	$(CRYSTAL) build telly-peppr.cr -o $(LINUX_TREE)/bin/$(BINARY) --release -D portable $(CRASH_LOG_FLAGS) \
		--link-flags "-L$(CURDIR)/vendor/lib"
	$(CRYSTAL) build telly-tunes.cr -o $(LINUX_TREE)/bin/$(TUNES_BINARY) --release -D portable \
		--link-flags "-L$(CURDIR)/vendor/lib"
	@cp $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(LINUX_TREE)/lib/
	@patchelf --set-rpath '$$ORIGIN/../lib' $(LINUX_TREE)/bin/$(BINARY) $(LINUX_TREE)/bin/$(TUNES_BINARY)
	@for REF in $$(ldd $(LINUX_TREE)/bin/$(BINARY) $(LINUX_TREE)/bin/$(TUNES_BINARY) $(LINUX_TREE)/lib/*.so \
			| awk '/=> \// && /($(LINUX_BUNDLED_LIBS))/ { print $$3 }' | sort -u); do \
		cp -L "$$REF" $(LINUX_TREE)/lib/ || exit 1; \
	done
	@chmod u+w $(LINUX_TREE)/lib/*
	@patchelf --set-rpath '$$ORIGIN' $(LINUX_TREE)/lib/*
	@cp -R $(BUNDLE_ASSETS) $(LINUX_TREE)/assets/
	@tar -C $(DIST_DIR) -czf $(LINUX_TREE).tar.gz $(notdir $(LINUX_TREE))
	@echo "Linux bundle created at $(LINUX_TREE)/ and $(LINUX_TREE).tar.gz"

# One AppImage per program, from the bundle tree. linuxdeploy copies the program,
# finds its libraries through the rpath set above and writes the AppImage; the
# assets are put where -D portable looks for them (usr/assets/resources).
# $(1) program, $(2) AppImage name, $(3) icon.
define linux_appimage
	@rm -rf $(DIST_DIR)/$(2).AppDir
	@mkdir -p $(DIST_DIR)/$(2).AppDir/usr/assets $(DIST_DIR)/icons
	@cp -R $(LINUX_TREE)/assets/resources $(DIST_DIR)/$(2).AppDir/usr/assets/
	@cp $(3) $(DIST_DIR)/icons/$(1).svg
	cd $(DIST_DIR) && OUTPUT=$(2)-$(LINUX_ARCH).AppImage $(LINUXDEPLOY_CMD) \
		--appdir $(2).AppDir \
		--executable $(notdir $(LINUX_TREE))/bin/$(1) \
		--desktop-file $(CURDIR)/assets/Linux/$(1).desktop \
		--icon-file icons/$(1).svg \
		--output appimage
endef

appimage: bundle-linux
	$(call linux_appimage,$(BINARY),TellyPeppr,assets/icons/telly_peppr_icon.svg)
	$(call linux_appimage,$(TUNES_BINARY),TellyTunes,assets/icons/telly_tunes_icon.svg)
	@echo "AppImages created in $(DIST_DIR)/"
