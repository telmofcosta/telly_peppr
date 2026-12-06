# macOS: shared libraries are .dylib files found through @rpath, and the
# programs ship as .app bundles (bundle-mac, bundle-tunes).

LIB_EXT = dylib
SHARED_LIB_FLAGS = -dynamiclib -install_name @rpath/$(notdir $@)
MINIAUDIO_SYS_LIBS = -framework CoreAudio -framework CoreFoundation \
	-framework AudioToolbox -framework AudioUnit -lpthread
RPATH_FLAGS = -rpath @loader_path/../vendor/lib
PLATFORM_LIBS = $(MACOPEN_DYLIB)

.PHONY: macopen bundle-mac bundle-tunes install-tunes

# --- macOS open-file handler ---
# vendor/mac_open.m catches the files macOS opens with the app (Open With,
# double-click, Dock drop).
MACOPEN_DYLIB = vendor/lib/libmacopen.dylib

macopen: $(MACOPEN_DYLIB)

$(MACOPEN_DYLIB): vendor/mac_open.m
	@mkdir -p vendor/lib
	$(CC) -O2 -fPIC -dynamiclib -fobjc-arc \
		-install_name @rpath/libmacopen.dylib \
		vendor/mac_open.m \
		-o $@ \
		-framework Cocoa

# --- Bundle / Dist ---
APP_NAME = TellyPeppr
APP_BUNDLE = $(BIN_DIR)/$(APP_NAME).app
APP_CONTENTS = $(APP_BUNDLE)/Contents
APP_MACOS = $(APP_CONTENTS)/MacOS
APP_FRAMEWORKS = $(APP_CONTENTS)/Frameworks
APP_RESOURCES = $(APP_CONTENTS)/Resources

TUNES_APP_NAME = TellyTunes
TUNES_APP_BUNDLE = $(BIN_DIR)/$(TUNES_APP_NAME).app

# Copies the Crystal runtime libraries (pcre2, bdw-gc) the binary $(1) links
# into the Frameworks folder $(2) and points the binary at the copies, so the
# app runs without Homebrew. Both depend only on libSystem.
define bundle_crystal_runtime
for REF in $$(otool -L $(1) | awk '/\/(libpcre2-8|libgc)\./ { print $$1 }'); do \
	NAME=$$(basename "$$REF"); \
	cp "$$REF" $(2)/ && chmod u+w $(2)/$$NAME && \
	install_name_tool -id "@executable_path/../Frameworks/$$NAME" $(2)/$$NAME && \
	install_name_tool -change "$$REF" "@executable_path/../Frameworks/$$NAME" $(1) || exit 1; \
done
endef

dist: deps
	$(MAKE) bundle-mac

bundle-mac: deps cimgui miniaudio macopen
	@echo "Creating macOS bundle..."
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(APP_MACOS) $(APP_FRAMEWORKS) $(APP_RESOURCES)
	$(CRYSTAL) build telly-peppr.cr -o $(APP_MACOS)/$(BINARY) --release -D mac_bundle $(CRASH_LOG_FLAGS) \
		--link-flags "-L$(CURDIR)/vendor/lib -rpath @loader_path/../vendor/lib -Wl,-headerpad_max_install_names"
	@cp $(CIMGUI_LIB) $(APP_FRAMEWORKS)/
	@cp $(MINIAUDIO_LIB) $(APP_FRAMEWORKS)/
	@cp $(MACOPEN_DYLIB) $(APP_FRAMEWORKS)/
	@rm -f $(APP_MACOS)/$(BINARY).dwarf
	@cp -R $(BUNDLE_ASSETS)/. $(APP_RESOURCES)/
	@cp assets/icons/telly_peppr_icon.icns $(APP_RESOURCES)/
	@GLFW_REF=$$(otool -L $(APP_MACOS)/$(BINARY) | awk '/libglfw/ { print $$1; exit }'); \
	if [ -n "$$GLFW_REF" ] && [ -f "$$GLFW_REF" ]; then \
		cp "$$GLFW_REF" $(APP_FRAMEWORKS)/; \
		install_name_tool -id "@executable_path/../Frameworks/libglfw.3.dylib" $(APP_FRAMEWORKS)/libglfw.3.dylib; \
		install_name_tool -change "$$GLFW_REF" "@executable_path/../Frameworks/libglfw.3.dylib" $(APP_MACOS)/$(BINARY); \
		CIMGUI_GLFW=$$(otool -L $(APP_FRAMEWORKS)/libcimgui.dylib | awk '/libglfw/ { print $$1; exit }'); \
		[ -z "$$CIMGUI_GLFW" ] || install_name_tool -change "$$CIMGUI_GLFW" "@executable_path/../Frameworks/libglfw.3.dylib" $(APP_FRAMEWORKS)/libcimgui.dylib; \
	fi
	@install_name_tool -id "@executable_path/../Frameworks/libcimgui.dylib" $(APP_FRAMEWORKS)/libcimgui.dylib
	@install_name_tool -id "@executable_path/../Frameworks/libminiaudio.dylib" $(APP_FRAMEWORKS)/libminiaudio.dylib
	@install_name_tool -id "@executable_path/../Frameworks/libmacopen.dylib" $(APP_FRAMEWORKS)/libmacopen.dylib
	@install_name_tool -change "@rpath/libmacopen.dylib" "@executable_path/../Frameworks/libmacopen.dylib" $(APP_MACOS)/$(BINARY)
	@install_name_tool -change "@rpath/libcimgui.dylib" "@executable_path/../Frameworks/libcimgui.dylib" $(APP_MACOS)/$(BINARY)
	@install_name_tool -change "@rpath/libminiaudio.dylib" "@executable_path/../Frameworks/libminiaudio.dylib" $(APP_MACOS)/$(BINARY)
	@install_name_tool -add_rpath "@executable_path/../Frameworks" $(APP_MACOS)/$(BINARY) 2>/dev/null || true
	@sed -e 's/@BINARY@/$(BINARY)/g' -e 's/@APP_NAME@/$(APP_NAME)/g' \
		assets/MacOS/Info.plist.in > $(APP_CONTENTS)/Info.plist
	@$(call bundle_crystal_runtime,$(APP_MACOS)/$(BINARY),$(APP_FRAMEWORKS))
	@codesign --force --deep --sign - $(APP_BUNDLE)
	@echo "Bundle created at $(APP_BUNDLE)"

# Telly Tunes as a macOS app. Run from the terminal, the program has no identity of its own: macOS
# credits what it reads to the terminal. As an app it is asked for in its own name, the first time
# it reads a protected folder (Downloads, Documents, Desktop), with the texts of the plist.
# The program and libcimgui both use GLFW; both must use the copy in the bundle, or two copies are
# loaded and the one ImGui asks does not know the window.
bundle-tunes: $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(MACOPEN_DYLIB)
	@echo "Creating the Telly Tunes macOS bundle..."
	@rm -rf $(TUNES_APP_BUNDLE)
	@mkdir -p $(TUNES_APP_BUNDLE)/Contents/MacOS $(TUNES_APP_BUNDLE)/Contents/Frameworks \
	          $(TUNES_APP_BUNDLE)/Contents/Resources/fonts
	$(CRYSTAL) build telly-tunes.cr -o $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY) --release -D mac_bundle \
		--link-flags "-L$(CURDIR)/vendor/lib -rpath @loader_path/../vendor/lib -Wl,-headerpad_max_install_names"
	@cp $(CIMGUI_LIB) $(MINIAUDIO_LIB) $(MACOPEN_DYLIB) $(TUNES_APP_BUNDLE)/Contents/Frameworks/
	@rm -f $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY).dwarf
	@cp -R assets/resources/fonts/. $(TUNES_APP_BUNDLE)/Contents/Resources/fonts/
	@cp assets/icons/telly_tunes_icon.icns $(TUNES_APP_BUNDLE)/Contents/Resources/
	@GLFW_REF=$$(otool -L $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY) | awk '/libglfw/ { print $$1; exit }'); \
	if [ -n "$$GLFW_REF" ] && [ -f "$$GLFW_REF" ]; then \
		cp "$$GLFW_REF" $(TUNES_APP_BUNDLE)/Contents/Frameworks/; \
		install_name_tool -id "@executable_path/../Frameworks/libglfw.3.dylib" $(TUNES_APP_BUNDLE)/Contents/Frameworks/libglfw.3.dylib; \
		install_name_tool -change "$$GLFW_REF" "@executable_path/../Frameworks/libglfw.3.dylib" $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY); \
		CIMGUI_GLFW=$$(otool -L $(TUNES_APP_BUNDLE)/Contents/Frameworks/libcimgui.dylib | awk '/libglfw/ { print $$1; exit }'); \
		[ -z "$$CIMGUI_GLFW" ] || install_name_tool -change "$$CIMGUI_GLFW" "@executable_path/../Frameworks/libglfw.3.dylib" $(TUNES_APP_BUNDLE)/Contents/Frameworks/libcimgui.dylib; \
	fi
	@install_name_tool -id "@executable_path/../Frameworks/libcimgui.dylib" $(TUNES_APP_BUNDLE)/Contents/Frameworks/libcimgui.dylib
	@install_name_tool -id "@executable_path/../Frameworks/libminiaudio.dylib" $(TUNES_APP_BUNDLE)/Contents/Frameworks/libminiaudio.dylib
	@install_name_tool -id "@executable_path/../Frameworks/libmacopen.dylib" $(TUNES_APP_BUNDLE)/Contents/Frameworks/libmacopen.dylib
	@install_name_tool -change "@rpath/libcimgui.dylib" "@executable_path/../Frameworks/libcimgui.dylib" $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY)
	@install_name_tool -change "@rpath/libminiaudio.dylib" "@executable_path/../Frameworks/libminiaudio.dylib" $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY)
	@install_name_tool -change "@rpath/libmacopen.dylib" "@executable_path/../Frameworks/libmacopen.dylib" $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY)
	@install_name_tool -add_rpath "@executable_path/../Frameworks" $(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY) 2>/dev/null || true
	@sed -e 's/@BINARY@/$(TUNES_BINARY)/g' -e 's/@APP_NAME@/Telly Tunes/g' \
		assets/MacOS/TellyTunes.Info.plist.in > $(TUNES_APP_BUNDLE)/Contents/Info.plist
	@$(call bundle_crystal_runtime,$(TUNES_APP_BUNDLE)/Contents/MacOS/$(TUNES_BINARY),$(TUNES_APP_BUNDLE)/Contents/Frameworks)
	@codesign --force --deep --sign - $(TUNES_APP_BUNDLE)
	@echo "Bundle created at $(TUNES_APP_BUNDLE)"

# Puts the bundle in ~/Applications, replacing the one there. ditto keeps the signature and attributes;
# the touch makes Finder look at the icon again.
install-tunes: bundle-tunes
	@mkdir -p $(HOME)/Applications
	@rm -rf $(HOME)/Applications/$(TUNES_APP_NAME).app
	@ditto $(TUNES_APP_BUNDLE) $(HOME)/Applications/$(TUNES_APP_NAME).app
	@touch $(HOME)/Applications/$(TUNES_APP_NAME).app
	@echo "Installed in $(HOME)/Applications/$(TUNES_APP_NAME).app"
