/* Thin C glue around miniaudio: hides ma_device / ma_pcm_rb struct
 * layouts behind opaque pointers, and bridges the data callback to a
 * ring-buffer drain so the Crystal side only has to push samples.
 *
 * Lifecycle:
 *   ma_glue_t* g = ma_glue_init(sample_rate_hz, channels, rb_frames);
 *   ma_glue_start(g);
 *   ...
 *   ma_glue_push(g, samples_f32, frame_count); // from producer
 *   uint32_t depth = ma_glue_available_read(g); // for drift corrector
 *   ...
 *   ma_glue_stop(g);
 *   ma_glue_uninit(g);
 */
#include "miniaudio.h"
#include <string.h>
#include <stdlib.h>

typedef struct {
    ma_device device;
    ma_pcm_rb rb;
    int       initialized;
} ma_glue_t;

static void on_data(ma_device* dev, void* output, const void* input, ma_uint32 frames) {
    (void)input;
    ma_glue_t* g = (ma_glue_t*)dev->pUserData;
    ma_uint8* out = (ma_uint8*)output;
    ma_uint32 channels = dev->playback.channels;
    ma_uint32 bytes_per_frame = channels * sizeof(float);
    ma_uint32 remaining = frames;

    while (remaining > 0) {
        ma_uint32 want = remaining;
        void*     buf  = NULL;
        if (ma_pcm_rb_acquire_read(&g->rb, &want, &buf) != MA_SUCCESS || want == 0) break;
        memcpy(out, buf, (size_t)want * bytes_per_frame);
        ma_pcm_rb_commit_read(&g->rb, want);
        out       += (size_t)want * bytes_per_frame;
        remaining -= want;
    }
    if (remaining > 0) memset(out, 0, (size_t)remaining * bytes_per_frame);
}

ma_glue_t* ma_glue_init(ma_uint32 sample_rate, ma_uint32 channels, ma_uint32 rb_frames) {
    ma_glue_t* g = (ma_glue_t*)calloc(1, sizeof(ma_glue_t));
    if (!g) return NULL;

    if (ma_pcm_rb_init(ma_format_f32, channels, rb_frames, NULL, NULL, &g->rb) != MA_SUCCESS) {
        free(g);
        return NULL;
    }

    ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
    cfg.playback.format   = ma_format_f32;
    cfg.playback.channels = channels;
    cfg.sampleRate        = sample_rate;
    cfg.dataCallback      = on_data;
    cfg.pUserData         = g;

    if (ma_device_init(NULL, &cfg, &g->device) != MA_SUCCESS) {
        ma_pcm_rb_uninit(&g->rb);
        free(g);
        return NULL;
    }
    g->initialized = 1;
    return g;
}

int ma_glue_start(ma_glue_t* g) {
    return (g && g->initialized) ? ma_device_start(&g->device) : -1;
}

int ma_glue_stop(ma_glue_t* g) {
    return (g && g->initialized) ? ma_device_stop(&g->device) : -1;
}

void ma_glue_uninit(ma_glue_t* g) {
    if (!g) return;
    if (g->initialized) {
        ma_device_uninit(&g->device);
        ma_pcm_rb_uninit(&g->rb);
    }
    free(g);
}

/* Push F32 samples into the ring buffer. Returns frames actually
 * written (may be < frames if the buffer is full). */
ma_uint32 ma_glue_push(ma_glue_t* g, const float* samples, ma_uint32 frames) {
    if (!g) return 0;
    ma_uint32 channels = g->device.playback.channels;
    ma_uint32 bytes_per_frame = channels * sizeof(float);
    const ma_uint8* src = (const ma_uint8*)samples;
    ma_uint32 written = 0;

    while (frames > 0) {
        ma_uint32 want = frames;
        void*     buf  = NULL;
        if (ma_pcm_rb_acquire_write(&g->rb, &want, &buf) != MA_SUCCESS || want == 0) break;
        memcpy(buf, src, (size_t)want * bytes_per_frame);
        ma_pcm_rb_commit_write(&g->rb, want);
        src     += (size_t)want * bytes_per_frame;
        frames  -= want;
        written += want;
    }
    return written;
}

ma_uint32 ma_glue_available_read(ma_glue_t* g) {
    return g ? ma_pcm_rb_available_read(&g->rb) : 0;
}

ma_uint32 ma_glue_available_write(ma_glue_t* g) {
    return g ? ma_pcm_rb_available_write(&g->rb) : 0;
}
