// Sets the interface scale of both programs: Dear ImGui's dark style with every
// size (padding, spacing, rounding, scrollbars ...) times *scale*, and text drawn
// at *scale* through style.FontScaleMain.
//
// ImGuiStyle::ScaleAllSizes rounds the sizes down, so scaling the current style
// again and again would drift. This starts from a fresh style each time. Neither
// program changes the style otherwise; colours pushed for a frame are not part
// of it.
//
// Compiled into libcimgui (make/vendor.mk) and exported with C linkage.

#include "imgui.h"

#if defined(_WIN32)
#define TELLY_EXPORT extern "C" __declspec(dllexport)
#else
#define TELLY_EXPORT extern "C" __attribute__((visibility("default")))
#endif

TELLY_EXPORT void telly_style_scale(float scale) {
  ImGuiStyle& style = ImGui::GetStyle();
  ImGuiStyle fresh;
  ImGui::StyleColorsDark(&fresh);
  fresh.ScaleAllSizes(scale);
  fresh.FontSizeBase = style.FontSizeBase;
  fresh.FontScaleDpi = style.FontScaleDpi;
  fresh.FontScaleMain = scale;
  style = fresh;
}
