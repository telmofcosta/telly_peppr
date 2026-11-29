# Windows: not built yet. bundle-windows is a sketch: it does not build the
# vendored libraries as DLLs.

LIB_EXT = dll

.PHONY: bundle-windows

dist: deps
	$(MAKE) bundle-windows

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
