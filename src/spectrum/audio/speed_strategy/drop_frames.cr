# Pitch preserved; entire emulator frames of audio are dropped when the ring is already full,
# and silence gaps appear when running slow. Current default. The only strategy that returns
# nil eagerly based on ring fill - the others always emit whatever they can produce.
class Spectrum::Audio::SpeedStrategy::DropFrames < Spectrum::Audio::SpeedStrategy
  @mix_buffer : Slice(Float32)

  def initialize(max_samples_per_frame : Int32, @skip_fill_samples : Int32)
    @mix_buffer = Slice(Float32).new(max_samples_per_frame, 0.0_f32)
  end

  def process(ctx : Spectrum::Audio::FrameContext) : Slice(Float32)?
    # The device drains the ring at wall-clock real-time. When the emulator runs faster than
    # 100 % the mixer would otherwise produce samples faster than they can be consumed,
    # filling the ring and paying the mix cost every emulated frame for nothing.
    return nil if ctx.audio_ring_fill >= @skip_fill_samples
    n = ctx.ula.generate_audio(@mix_buffer, ctx.effective_rate, ctx.frame_tstates)
    n > 0 ? @mix_buffer[0, n] : nil
  end

  def reset : Nil
  end
end
