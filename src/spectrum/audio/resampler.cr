# Linear-interpolation resampler used by the `resample_linear` audio speed mode.
#
# The mixer is invoked at the machine's real clock and produces `src_count` samples per emulator
# frame. We then resample to a different output rate so the wall-clock duration of the played-back
# audio matches one emulator frame at the user's target speed. At target_speed_pct > 100 output is
# shorter (decimation); at < 100 it's longer (interpolation). Either way pitch shifts with speed.
#
# State persists across frames so the fractional source position rolls cleanly through frame
# boundaries, and a "phantom" previous sample sits at logical position 0 of the next frame so
# linear interpolation across the join uses the actual last sample of the previous frame.
class Spectrum::Audio::LinearResampler
  @phase : Float64 = 0.0
  @prev_last : Float32 = 0.0_f32
  @has_prev : Bool = false

  def reset : Nil
    @phase = 0.0
    @prev_last = 0.0_f32
    @has_prev = false
  end

  # Resamples *src*[0..src_count) into *out*. *step* is the source-position advance per output
  # sample - i.e. `speed_pct / 100`. Returns the number of output samples written.
  def process(src : Slice(Float32), src_count : Int32, step : Float32,
              dst : Slice(Float32)) : Int32
    return 0 if src_count <= 0
    out_n = 0
    src_n_f = src_count.to_f64
    step_f = step.to_f64
    out_cap = dst.size
    while @phase < src_n_f && out_n < out_cap
      i = @phase.to_i32
      frac = (@phase - i.to_f64).to_f32
      s0 = if i == 0
             @has_prev ? @prev_last : src[0]
           else
             src[i - 1]
           end
      s1 = src[i]
      dst[out_n] = s0 * (1.0_f32 - frac) + s1 * frac
      out_n += 1
      @phase += step_f
    end
    # Roll phase to next frame's coords. The just-consumed src[src_count - 1] becomes the new
    # phantom at logical position 0; in the next frame, src[0] sits at logical position 1.
    @phase -= src_n_f
    @phase = 0.0 if @phase < 0.0
    @prev_last = src[src_count - 1]
    @has_prev = true
    out_n
  end
end
