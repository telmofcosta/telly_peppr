# Fuse-style. The mixer is driven with a speed_scale != 1.0 so AY tones and beeper edges
# shift pitch in lockstep with target speed. Aliasing above 100 % is attenuated by an 8-tap
# FIR via AAFir#apply_for_speed!.
class Spectrum::Audio::SpeedStrategy::RateCompress < Spectrum::Audio::SpeedStrategy
  @aa_fir : Spectrum::Audio::AAFir
  @mix_buffer : Slice(Float32)

  def initialize(max_samples_per_frame : Int32)
    @aa_fir = Spectrum::Audio::AAFir.new
    @mix_buffer = Slice(Float32).new(max_samples_per_frame, 0.0_f32)
  end

  def process(ctx : Spectrum::Audio::FrameContext) : Slice(Float32)?
    scale = ctx.speed_pct.to_f64 / 100.0
    scale = 1.0e-3 if scale < 1.0e-3
    n = ctx.ula.generate_audio(@mix_buffer, ctx.effective_rate, ctx.frame_tstates, scale)
    return nil if n <= 0
    @aa_fir.apply_for_speed!(@mix_buffer, n, ctx.effective_rate, ctx.speed_pct)
    @mix_buffer[0, n]
  end

  def reset : Nil
    @aa_fir.reset
  end
end
