# MAME-style. Mixer runs at the real clock; output is linearly resampled to the device rate
# scaled by speed_pct. Pitch shifts. AA filter applied to the source on the > 100 % side via
# AAFir#apply_for_speed!.
class Spectrum::Audio::SpeedStrategy::ResampleLinear < Spectrum::Audio::SpeedStrategy
  @aa_fir : Spectrum::Audio::AAFir
  @resampler : Spectrum::Audio::LinearResampler
  @mix_buffer : Slice(Float32)
  @output_buffer : Slice(Float32)

  def initialize(max_samples_per_frame : Int32)
    @aa_fir = Spectrum::Audio::AAFir.new
    @resampler = Spectrum::Audio::LinearResampler.new
    @mix_buffer = Slice(Float32).new(max_samples_per_frame, 0.0_f32)
    # Worst case at MIN_SPEED_PCT: one source sample expands to (100 / MIN_SPEED_PCT) outputs.
    max_out = (max_samples_per_frame.to_f32 * 100.0_f32 / MIN_SPEED_PCT).ceil.to_i
    @output_buffer = Slice(Float32).new(max_out, 0.0_f32)
  end

  def process(ctx : Spectrum::Audio::FrameContext) : Slice(Float32)?
    n = ctx.ula.generate_audio(@mix_buffer, ctx.effective_rate, ctx.frame_tstates)
    return nil if n <= 0
    @aa_fir.apply_for_speed!(@mix_buffer, n, ctx.effective_rate, ctx.speed_pct)
    step = ctx.speed_pct / 100.0_f32
    out_n = @resampler.process(@mix_buffer, n, step, @output_buffer)
    return nil if out_n <= 0
    @output_buffer[0, out_n]
  end

  def reset : Nil
    @aa_fir.reset
    @resampler.reset
  end
end
