/* Single-translation-unit miniaudio build. Links into libminiaudio.dylib
 * which exposes the entire miniaudio C API (ma_device_*, ma_pcm_rb_*,
 * etc.) for FFI from Crystal. */
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
