# WSOLA time-stretch. Pitch preserved at any speed at the cost of CPU and transient smearing.
# Wraps Spectrum::Audio::WSOLA - the strategy is the policy/binding; the algorithm lives in
# `src/spectrum/audio/wsola.cr`.
class Spectrum::Audio::SpeedStrategy::Wsola < Spectrum::Audio::SpeedStrategy
  # Defensive headroom over the nominal worst-case output size. The WSOLA core respects
  # `dst.size`, so this is belt-and-braces against future changes to the hop / rounding math.
  OUTPUT_HEADROOM = 64

  @wsola : Spectrum::Audio::WSOLA
  @mix_buffer : Slice(Float32)
  @output_buffer : Slice(Float32)

  def initialize(max_samples_per_frame : Int32)
    @wsola = Spectrum::Audio::WSOLA.new
    @mix_buffer = Slice(Float32).new(max_samples_per_frame, 0.0_f32)
    # Worst case at MIN_SPEED_PCT: one source sample expands to (100 / MIN_SPEED_PCT) outputs.
    max_out = (max_samples_per_frame.to_f32 * 100.0_f32 / MIN_SPEED_PCT).ceil.to_i + OUTPUT_HEADROOM
    @output_buffer = Slice(Float32).new(max_out, 0.0_f32)
  end

  def process(ctx : Spectrum::Audio::FrameContext) : Slice(Float32)?
    n = ctx.ula.generate_audio(@mix_buffer, ctx.effective_rate, ctx.frame_tstates)
    return nil if n <= 0
    out_n = @wsola.process(@mix_buffer, n, ctx.speed_pct, @output_buffer)
    return nil if out_n <= 0
    @output_buffer[0, out_n]
  end

  def reset : Nil
    @wsola.reset
  end
end
