# WSOLA (Waveform Similarity Overlap-Add) time-stretch used by the `wsola` audio speed mode.
#
# Pitch is preserved at any target speed by stretching or compressing the time axis. The trick:
# we read overlapping analysis frames from the source at the desired rate, and for each one we
# search a small lag window for the best alignment with the previous synthesis tail, then sum
# (Hann-windowed) into the output. Match search keeps phase coherent enough for tonal content
# (AY chiptunes, sustained beeper notes); the cost is transient smearing on percussive material.
#
# 44.1 kHz mono baseline; the constants match the plan and aren't intended to be tuned at runtime.
class Spectrum::Audio::WSOLA
  # Window / hop / search constants. Sized larger than the plan's original draft to fix audible
  # flutter and improve tonal stability for ZX-class content:
  #   - FRAME_SIZE 1024 ~ 23 ms gives the OLA more harmonic context per hop, so sustained AY
  #     tones don't beat against the 5.8 ms hop rate the smaller window produced.
  #   - SEARCH 256 ~ 5.8 ms covers at least one full period of any tone down to ~170 Hz, so the
  #     lag search can phase-align bass content (smaller SEARCH made bass tones flutter because
  #     no candidate lag landed on a period boundary).
  FRAME_SIZE = 1024
  HOP_SYNTH  =  512
  SEARCH     =  256

  # Safety cap on the source ring. Worst-case retention at the slowest allowed speed (10 %) is
  # one emulator frame of source (~882 samples) plus the lookback for correlation
  # (HOP_SYNTH + SEARCH + margin); 12 000 leaves ample headroom.
  RING_MAX = 12_000

  @hann : StaticArray(Float32, FRAME_SIZE)
  @source_ring : Deque(Float32)
  @source_base : Int64
  @source_pos : Float64
  @prev_tail : StaticArray(Float32, HOP_SYNTH)
  @overlap_buf : StaticArray(Float32, HOP_SYNTH)
  @primed : Bool

  # Each synthesis hop produces HOP_SYNTH OLA samples, but the per-call output budget rarely
  # divides evenly by HOP_SYNTH. The leftover OLA tail at the end of a call lives here until the
  # next call emits it. Without this buffer, the algorithm would discard the tail and start a
  # fresh hop on the next call, producing a HOP-quantized phase skip every emulator-frame
  # boundary (~50 Hz buzz at 101 % - most audible at low stretch factors where the OLA is
  # otherwise excellent).
  @pending_out : StaticArray(Float32, HOP_SYNTH)
  @pending_count : Int32

  # Numerator carried across calls so the long-term output rate is exactly
  # `src_count * 100 / speed_pct`. Plain per-call rounding leaves a few-tenths-of-a-sample
  # bias (e.g. at 1000 % the ideal 88.3 rounds to 88, losing 0.3/call); over thousands of
  # calls the bias drifts source_pos behind source rate, the ring grows to RING_MAX, and the
  # safety branch in `trim_ring` walks @source_base past @source_pos -> permanent silence.
  # Integer math; bounded in [0, speed_pct_int) after each subtraction, so Int64 has more
  # range than we'll ever use. Requires speed_pct to be whole-percent (enforced by the
  # `target_speed_pct=` setter in Gui::ImGuiPanels).
  @out_residual_num : Int64

  def initialize
    @hann = StaticArray(Float32, FRAME_SIZE).new(0_f32)
    # Periodic Hann (denominator = N, not N-1): gives exact constant-overlap-add at 50 %
    # overlap, so a constant source reconstructs to unity gain without amplitude ripple.
    FRAME_SIZE.times do |i|
      @hann[i] = (0.5 * (1.0 - Math.cos(2.0 * Math::PI * i / FRAME_SIZE))).to_f32
    end
    @source_ring = Deque(Float32).new(RING_MAX)
    @source_base = 0_i64
    @source_pos = 0.0
    @prev_tail = StaticArray(Float32, HOP_SYNTH).new(0_f32)
    @overlap_buf = StaticArray(Float32, HOP_SYNTH).new(0_f32)
    @pending_out = StaticArray(Float32, HOP_SYNTH).new(0_f32)
    @pending_count = 0
    @primed = false
    @out_residual_num = 0_i64
  end

  # Clears all state. Call on mode change or reset so stale frames don't bleed in.
  def reset : Nil
    @source_ring.clear
    @source_base = 0_i64
    @source_pos = 0.0
    HOP_SYNTH.times do |i|
      @prev_tail[i] = 0_f32
      @overlap_buf[i] = 0_f32
      @pending_out[i] = 0_f32
    end
    @pending_count = 0
    @primed = false
    @out_residual_num = 0_i64
  end

  # Process one emulator-frame of source audio. *speed_pct* is the target emulation speed
  # percentage (50 = half-speed -> output is 2x as long; 200 = double-speed -> half as long).
  # Returns the number of output samples written.
  # ameba:disable Metrics/CyclomaticComplexity
  def process(src : Slice(Float32), src_count : Int32, speed_pct : Float32,
              dst : Slice(Float32)) : Int32
    return 0 if src_count <= 0

    src_count.times { |i| @source_ring << src[i] }

    # Pass-through near 100 %. The search is wasted CPU on a no-op stretch, and the OLA can
    # introduce subtle artifacts that the user would A/B against other modes - identical
    # output at 100 % is part of the verification matrix.
    if (speed_pct - 100.0_f32).abs < 0.5_f32
      n = Math.min(src_count, dst.size)
      n.times { |i| dst[i] = src[i] }
      @source_pos += n.to_f64
      HOP_SYNTH.times do |i|
        @prev_tail[i] = 0_f32
        @overlap_buf[i] = 0_f32
        @pending_out[i] = 0_f32
      end
      @pending_count = 0
      @primed = false
      @out_residual_num = 0_i64
      trim_ring
      return n
    end

    speed_pct_int = speed_pct.to_i32
    @out_residual_num += src_count.to_i64 * 100_i64
    out_count = (@out_residual_num // speed_pct_int).to_i32
    out_count = dst.size.to_i32 if out_count > dst.size
    @out_residual_num -= out_count.to_i64 * speed_pct_int.to_i64
    return 0 if out_count <= 0

    step_per_hop = HOP_SYNTH.to_f64 * speed_pct.to_f64 / 100.0
    emitted = 0

    # Drain unemitted OLA tail from the previous call before starting new hops, so the audio
    # stream stays continuous across call boundaries.
    if @pending_count > 0
      drain = Math.min(@pending_count, out_count)
      k = 0
      while k < drain
        dst[k] = @pending_out[k]
        k += 1
      end
      # Shift remaining pending down.
      shift = @pending_count - drain
      k = 0
      while k < shift
        @pending_out[k] = @pending_out[k + drain]
        k += 1
      end
      @pending_count = shift
      emitted = drain
    end

    while emitted < out_count
      center = @source_pos
      ring_hi = (@source_base + @source_ring.size).to_f64
      # Only require that a lag-0 read [center, center+FRAME_SIZE] fits in the ring. Negative
      # lookback near the start of the stream is fine - the correlation loop below skips lags
      # whose candidate window goes out of bounds. Stalling on lookback was the bug that made
      # WSOLA emit silence forever: @source_pos starts at 0 so need_lo = -SEARCH is always
      # below ring_lo, the check fired every frame, and @source_pos never advanced.
      if (center + FRAME_SIZE) > ring_hi
        # Source isn't ready for another hop. Return what we have rather than padding with
        # zeros - silence is audible; a slightly shorter buffer just dips the audio ring depth,
        # which the drift controller absorbs.
        break
      end

      # For smooth OLA we want the new frame's first HOP_SYNTH source samples to look like the
      # second half of the previous analysis frame (saved in @prev_tail). Candidate analysis
      # starts at center+lag, so the matching window is source[center+lag .. +HOP_SYNTH]. We
      # additionally require the full FRAME_SIZE read at that lag to be in-bounds since we'll
      # use whichever lag wins for the subsequent windowed read.
      #
      # The similarity score is normalized cross-correlation
      #   corr(prev_tail, cand) / sqrt(energy(cand))
      # rather than raw sum-of-products. Plain SoP biases the search toward loud candidates,
      # which on ZX content (occasional large beeper transients) caused the lag picker to track
      # amplitude rather than waveform shape.
      lag = 0
      if @primed
        best_score = -Float64::INFINITY
        l_idx = -SEARCH
        while l_idx <= SEARCH
          cand_abs = center + l_idx.to_f64
          cand_rel = (cand_abs - @source_base.to_f64).to_i32
          if cand_rel >= 0 && cand_rel + FRAME_SIZE <= @source_ring.size
            dot = 0.0
            energy = 0.0
            k = 0
            while k < HOP_SYNTH
              s = @source_ring[cand_rel + k].to_f64
              dot += @prev_tail[k].to_f64 * s
              energy += s * s
              k += 1
            end
            score = dot / Math.sqrt(energy + 1.0e-9)
            if score > best_score
              best_score = score
              lag = l_idx
            end
          end
          l_idx += 1
        end
      end

      read_abs = center + lag.to_f64
      read_rel = (read_abs - @source_base.to_f64).to_i32
      if read_rel < 0 || read_rel + FRAME_SIZE > @source_ring.size
        # Fall back to lag=0 if the chosen lag's read is out of bounds. Should be rare since
        # the correlation loop already filters by bounds, but defensive.
        read_rel = (center - @source_base.to_f64).to_i32
        if read_rel < 0 || read_rel + FRAME_SIZE > @source_ring.size
          break
        end
      end

      windowed = StaticArray(Float32, FRAME_SIZE).new(0_f32)
      k = 0
      while k < FRAME_SIZE
        windowed[k] = @source_ring[read_rel + k] * @hann[k]
        k += 1
      end

      # Compute the full OLA region for this hop (HOP_SYNTH samples). Emit what fits in the
      # remaining output budget; stash the rest in @pending_out so the next call resumes
      # mid-OLA-region instead of dropping it and starting a fresh hop (which would skip
      # HOP - n_emit source samples and produce a click at every emulator-frame boundary).
      ola = StaticArray(Float32, HOP_SYNTH).new(0_f32)
      k = 0
      while k < HOP_SYNTH
        ola[k] = @overlap_buf[k] + windowed[k]
        k += 1
      end

      n_emit = Math.min(HOP_SYNTH, out_count - emitted)
      k = 0
      while k < n_emit
        dst[emitted + k] = ola[k]
        k += 1
      end
      if n_emit < HOP_SYNTH
        @pending_count = HOP_SYNTH - n_emit
        k = 0
        while k < @pending_count
          @pending_out[k] = ola[n_emit + k]
          k += 1
        end
      end

      # Second half of the windowed frame becomes the next overlap-add prefix.
      k = 0
      while k < HOP_SYNTH
        @overlap_buf[k] = windowed[k + HOP_SYNTH]
        k += 1
      end

      # @prev_tail is the raw (unwindowed) source samples that occupy the second half of the
      # current analysis frame - i.e. the "natural continuation" of the just-emitted hop. The
      # next iteration's lag search picks a position whose first HOP_SYNTH source samples best
      # match these, so the OLA seam joins waveforms at coherent phase.
      k = 0
      while k < HOP_SYNTH
        @prev_tail[k] = @source_ring[read_rel + HOP_SYNTH + k]
        k += 1
      end

      emitted += n_emit
      @source_pos += step_per_hop
      @primed = true
    end

    trim_ring
    emitted
  end

  private def trim_ring : Nil
    # Drop source samples that no future correlation can need. The most demanding lookback is
    # HOP_SYNTH (the @prev_tail length) plus SEARCH (the lag range), since the correlation start
    # position is (center + lag) - HOP_SYNTH; the worst case is lag = -SEARCH. A 64-sample margin
    # absorbs the fractional advance per hop and protects against off-by-one.
    keep_from = @source_pos.to_i64 - HOP_SYNTH - SEARCH - 64
    if keep_from > @source_base
      drop = keep_from - @source_base
      ring_size = @source_ring.size.to_i64
      drop = ring_size if drop > ring_size
      drop.times { @source_ring.shift }
      @source_base += drop
    end
    if @source_ring.size > RING_MAX
      excess = @source_ring.size - RING_MAX
      excess.times { @source_ring.shift }
      @source_base += excess
    end
  end
end
