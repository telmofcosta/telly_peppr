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
