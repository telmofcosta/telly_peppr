# Short windowed-sinc FIR low-pass filter used as an anti-aliasing pre-stage by the
# `rate_compress` and `resample_linear` audio speed modes when the emulator runs faster than 100%.
# Eight taps is a deliberate trade: cheap enough that we can configure the cutoff per frame, but
# long enough to attenuate energy above the new Nyquist by ~30 dB - audibly cleaner than no
# filtering, without spending CPU we'd rather give the emulator core.
#
# Linear-phase symmetric impulse response (Hann-windowed sinc), so transients shift uniformly with
# no phase distortion. The half-sample group delay is ~3.5 samples ~ 80 us at 44.1 kHz, well below
# perceptible.
class Spectrum::Audio::AAFir
  TAPS = 8

  @coeffs : StaticArray(Float32, 8)
  @history : StaticArray(Float32, 8)
  @configured_cutoff : Float32

  def initialize
    @coeffs = StaticArray(Float32, 8).new(0_f32)
    @history = StaticArray(Float32, 8).new(0_f32)
    @configured_cutoff = -1.0_f32
    self.cutoff = 0.5_f32
  end

  # *cutoff_norm* is the cutoff frequency expressed as a fraction of the sample rate
  # (i.e. cutoff_hz / sample_rate). Valid range is (0, 0.5]; 0.5 is Nyquist and effectively
  # disables the filter (passband to the band edge). Small values mean a sharper low-pass.
  # No-ops if the cutoff matches the last configuration.
  def cutoff=(cutoff_norm : Float32) : Nil
    return if (@configured_cutoff - cutoff_norm).abs < 1.0e-4_f32
    @configured_cutoff = cutoff_norm
    fc = cutoff_norm.to_f64.clamp(0.001, 0.5)
    center = (TAPS - 1) / 2.0
    sum = 0.0
    TAPS.times do |tap_i|
      x = tap_i - center
      sinc = if x.abs < 1.0e-9
               2.0 * fc
             else
               Math.sin(2.0 * Math::PI * fc * x) / (Math::PI * x)
             end
      hann = 0.5 * (1.0 - Math.cos(2.0 * Math::PI * tap_i / (TAPS - 1)))
      tap = sinc * hann
      @coeffs[tap_i] = tap.to_f32
      sum += tap
    end
    # Unity DC gain so the filter doesn't change loudness.
    inv = 1.0 / sum
    TAPS.times { |tap_i| @coeffs[tap_i] = (@coeffs[tap_i].to_f64 * inv).to_f32 }
  end

  def reset : Nil
    TAPS.times { |i| @history[i] = 0_f32 }
  end

  # Cutoff policy used by the audio-speed-mode strategies when the emulator runs faster than
  # real-time. The new Nyquist scales as `(sample_rate/2) * (100/speed_pct)`; we set the FIR
  # cutoff to 0.9 of that (the 0.45 in the formula is `0.9 / 2`) but floor it at 8 kHz so
  # high-register AY treble stays audible at extreme speeds - we trade aliasing above ~250 %
  # for keeping the band present. Below 100 % the source is being upsampled so no cutoff is
  # meaningful; the strategies bypass the filter entirely in that case.
  def self.cutoff_for_speed(speed_pct : Float32, sample_rate : Int32) : Float32
    raw = 0.45_f32 * 100.0_f32 / speed_pct
    floor = 8000.0_f32 / sample_rate.to_f32
    cutoff = Math.max(raw, floor)
    cutoff = 0.5_f32 if cutoff > 0.5_f32
    cutoff
  end

  # Convenience: reconfigure for *speed_pct* and apply in one call. No-op when *speed_pct* <=
  # 100 (source is being upsampled, no aliasing to filter). Strategies use this so the AA
  # cutoff policy and the "only above 100 %" rule live in one place.
  def apply_for_speed!(buf : Slice(Float32), count : Int32,
                       sample_rate : Int32, speed_pct : Float32) : Nil
    return if speed_pct <= 100.0_f32
    self.cutoff = AAFir.cutoff_for_speed(speed_pct, sample_rate)
    process(buf, count)
  end

  # Filter *buf*[0..count) in-place. History persists across calls so successive frames
  # filter continuously.
  def process(buf : Slice(Float32), count : Int32) : Nil
    h0 = @history[0]; h1 = @history[1]; h2 = @history[2]; h3 = @history[3]
    h4 = @history[4]; h5 = @history[5]; h6 = @history[6]; h7 = @history[7]
    c0 = @coeffs[0]; c1 = @coeffs[1]; c2 = @coeffs[2]; c3 = @coeffs[3]
    c4 = @coeffs[4]; c5 = @coeffs[5]; c6 = @coeffs[6]; c7 = @coeffs[7]
    i = 0
    while i < count
      # Shift register: h0 is newest.
      h7 = h6; h6 = h5; h5 = h4; h4 = h3
      h3 = h2; h2 = h1; h1 = h0; h0 = buf[i]
      buf[i] = h0 * c0 + h1 * c1 + h2 * c2 + h3 * c3 +
               h4 * c4 + h5 * c5 + h6 * c6 + h7 * c7
      i += 1
    end
    @history[0] = h0; @history[1] = h1; @history[2] = h2; @history[3] = h3
    @history[4] = h4; @history[5] = h5; @history[6] = h6; @history[7] = h7
  end
end
