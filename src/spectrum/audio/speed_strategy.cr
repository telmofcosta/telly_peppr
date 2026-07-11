# Strategy base class for the four AudioSpeedMode variants. Each concrete subclass
# (in src/spectrum/audio/speed_strategy/) owns the DSP state and the buffers for its mode and
# encapsulates "what to do with one emulator frame's worth of audio." The dispatcher in
# Gui::AudioPipeline holds a { AudioSpeedMode -> AudioSpeedStrategy } map and delegates per
# frame; the dispatch is data, not code. Adding a new mode means adding one enum variant, one
# strategy class, and a branch in the `case ... in` in Gui::AudioPipeline#initialize plus the
# Gui::Strings::AudioSpeed label/tooltip helpers - the exhaustive matches make the compiler
# refuse to build until every branch exists, so consumers can't go out of sync with the enum.
#
# Strategies live in Spectrum:: (not Gui::) because they are pure DSP and depend only on
# Spectrum:: primitives - ULA, AY, AAFir, LinearResampler, WSOLA. The audio device that
# drains the ring is a GUI concern, but the strategies only see a plain Int32 ring-fill via
# the AudioFrameContext; no GUI types cross this seam. A future headless audio path can
# reuse the strategies as-is.

# Per-frame inputs the pipeline hands every strategy. A struct so the abstract method
# signature stays single-argument and call sites are self-documenting.
struct Spectrum::Audio::FrameContext
  getter ula : Spectrum::ULA::ULA48K
  getter frame_tstates : Int64
  getter speed_pct : Float32
  getter effective_rate : Int32
  # Current ring-buffer fill in samples. Only DropFrames uses it (to skip work when the device
  # is already saturated); the other strategies ignore it.
  getter audio_ring_fill : Int32

  def initialize(@ula, @frame_tstates, @speed_pct, @effective_rate, @audio_ring_fill)
  end
end

abstract class Spectrum::Audio::SpeedStrategy
  # Lower bound of the target-speed slider. Strategies use it to size their output buffers for
  # the worst case (slowest playback = most output samples per source frame). The GUI's slider
  # range (`Gui::ImGuiPanels` speed slider) and the persistence-load clamp
  # (`Gui::App#hydrate_panels_from_config`) both reference this constant, so the floor lives in
  # one place. Note: the slider's max (1000) is paired with this min so the geometric mean
  # (100 %) sits at the linear midpoint - if you change this value, update the slider max too.
  MIN_SPEED_PCT = 10.0_f32

  # Produce samples for one emulator frame. Returns a slice ready to push to the audio device,
  # or nil if no samples were produced (silence gap, skip, or priming). The slice is a view
  # into a buffer the strategy owns; it's valid until the next call into the same strategy.
  abstract def process(ctx : Spectrum::Audio::FrameContext) : Slice(Float32)?

  # Clear any cross-frame DSP state. Called by Gui::AudioPipeline when the active mode
  # changes so stale buffers from one mode don't bleed into the next.
  abstract def reset : Nil
end
