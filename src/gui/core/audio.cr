require "../bindings/miniaudio"

# Audio sink built on miniaudio in push mode.
#
# miniaudio runs its own backend thread that pulls samples from a ring
# buffer via a data callback (see vendor/ma_glue.c#on_data). The
# emulator *pushes* per-emulated-frame samples into that ring buffer;
# the callback drains them.
#
# `available_samples` returns the ring-buffer fill in samples (= frames
# for mono) - that's the signal the audio drift corrector reads to
# nudge the effective sample rate toward a setpoint.
class Gui::Audio
  # Ring buffer holds ~370 ms at 44.1 kHz mono - comfortably above the mixer's per-frame burst (~880
  # samples at 50 Hz) plus the drift corrector's setpoint, so a brief host hitch doesn't underrun.
  RB_FRAMES = 16_384_u32

  @glue : LibMA::Glue*
  @available : Bool

  getter? available : Bool

  def initialize(sample_rate : Int32, channels : Int32 = 1)
    @glue = LibMA.init(sample_rate.to_u32, channels.to_u32, RB_FRAMES)
    if @glue.null?
      @available = false
      STDERR.puts "miniaudio init failed; continuing without sound."
      return
    end

    if LibMA.start(@glue) != 0
      LibMA.uninit(@glue)
      @glue = Pointer(LibMA::Glue).null
      @available = false
      STDERR.puts "miniaudio device start failed; continuing without sound."
      return
    end
    @available = true
  end

  # Push F32 mono samples to the device. No-op when audio is unavailable.
  # Returns frames actually written (may be < `frames` if the ring is full
  # - in practice that only happens during long pauses).
  def push(samples : Pointer(Float32), frames : Int32) : Int32
    return 0 unless @available
    LibMA.push(@glue, samples, frames.to_u32).to_i32
  end

  # Queue depth in samples. Pairs with `push` for the drift corrector.
  def available_samples : Int32
    return 0 unless @available
    LibMA.available_read(@glue).to_i32
  end

  def cleanup : Nil
    return unless @available
    LibMA.stop(@glue)
    LibMA.uninit(@glue)
    @glue = Pointer(LibMA::Glue).null
    @available = false
  end
end
