# Audio mixer for the ZX Spectrum beeper, tape EAR signal, and AY sound chip.
#
# On real hardware the beeper and tape EAR input are both hardwired to the
# speaker through the analog circuit, so the loading sound is heard even
# without software echoing to the beeper. This class emulates that mix,
# and additionally mixes the AY-3-8912 sound chip output (128K models).
#
# The mixer runs on a per-frame basis: the ULA records beeper transitions
# during CPU execution, then `generate` walks those transitions alongside
# the tape's pulse list and AY output to produce PCM samples.
#
# A persistent fractional sample clock (in T-states) rolls across frame
# boundaries, naturally alternating between 880 and 881 samples per frame
# at 44100 Hz - drift-free audio without explicit compensation.
#
# A DC-blocking high-pass filter removes the constant component so an
# idle beeper/tape produces true silence.
class Spectrum::Audio::AudioMixer
  # Beeper output volume (0.0-1.0). Kept moderate to avoid clipping.
  BEEPER_VOLUME = 0.3_f32

  # Tape audio volume. Slightly lower than the beeper to match the real
  # Spectrum's analog mix (EAR input → speaker through a resistor).
  TAPE_VOLUME = 0.2_f32

  # Master volume multiplier (0.0-1.0). Applied to the final mixed output
  # before the DC-blocking filter. Set from the UI settings panel.
  property master_volume : Float32 = 1.0_f32

  # DC-blocking filter coefficient. Close to 1.0 gives a slow rolloff (~7 Hz cutoff at 44100 Hz),
  # removing the DC component from the beeper signal so a constant level produces silence.
  DC_FILTER_ALPHA = 0.995_f32

  # Beeper state transitions recorded during the current frame.
  # Each entry is {absolute_tstates, new_level}. Cleared on `begin_frame`.
  @beeper_transitions : Array({Int64, UInt8}) = Array({Int64, UInt8}).new

  # T-state at which the current frame started (set by `begin_frame`).
  @frame_start_tstates : Int64 = 0

  # Beeper level at the start of the current frame.
  @frame_beeper_start : UInt8 = 0_u8

  # Sub-frame offset (in T-states) of the next audio sample relative to the frame boundary. Persists
  # across frames as a small fractional remainder (typically within ±one sample period ≈ ±79
  # T-states), avoiding unbounded growth and preserving Float64 precision indefinitely.
  @sample_clock : Float64 = 0.0

  # Tape player reference for pulse list access during mixing.
  @tape : Spectrum::Tape::Cassette? = nil

  # AY-3-8912 sound chip reference (128K models only).
  # When set, AY output is mixed into the audio during generate().
  @ay : Spectrum::Audio::AY? = nil

  # Separate tape audio cursor - walks the tape's pulse list independently of the CPU-driven ear_bit
  # cursor. On a real Spectrum, the EAR input is hardwired to the speaker through the analog
  # circuit, so the loading sound is heard even without software echoing to the beeper.
  @tape_audio_index : Int32 = 0
  @tape_audio_level : Bool = false
  @tape_audio_pulse_end : Int64 = 0 # absolute T-state when current pulse ends

  # Tracks `tape.playing?` across frames so `begin_frame` can resync the mixer cursor on the rising
  # edge - needed when the user stops, seeks via prev/next, and presses play again.
  @prev_tape_playing : Bool = false

  # DC-blocking filter state (persists across frames for continuity).
  @dc_filter_prev_in : Float32 = 0.0_f32
  @dc_filter_prev_out : Float32 = 0.0_f32

  # Sets the tape player and resets the audio cursor.
  def tape=(tape : Spectrum::Tape::Cassette?) : Nil
    @tape = tape
    reset_tape_audio_cursor
  end

  # Sets the AY sound chip for mixing (128K models).
  def ay=(@ay : Spectrum::Audio::AY?)
  end

  # Records a beeper level change at the given T-state. Called by the ULA
  # on port 0xFE writes when bit 4 changes.
  def record_beeper(tstates : Int64, level : UInt8) : Nil
    @beeper_transitions << {tstates, level}
  end

  # Prepares the mixer for a new frame. Records the starting T-state and
  # beeper level, and clears the transition list.
  def begin_frame(tstates : Int64, beeper_level : UInt8) : Nil
    @frame_start_tstates = tstates
    @frame_beeper_start = beeper_level
    @beeper_transitions.clear

    # Resync tape audio cursor on the rising edge of `playing?` so the mixer
    # picks up the tape's current pulse position whenever playback (re)starts -
    # including after the user stops, seeks via prev/next, and presses play.
    if tape = @tape
      now_playing = tape.playing?
      if now_playing && !@prev_tape_playing && tape.pulses.size > 0
        sync_tape_audio(tstates)
      end
      @prev_tape_playing = now_playing
    end
  end

  # Syncs the tape audio cursor to match the tape's current pulse position.
  # Call after seeking the tape to a new segment.
  def sync_tape_audio(tstates : Int64) : Nil
    if tape = @tape
      @tape_audio_index = tape.pulse_index
      @tape_audio_level = tape.pulse_levels[@tape_audio_index]? || false
      @tape_audio_pulse_end = tstates + (tape.pulses[@tape_audio_index]? || 0_i64)
    end
  end

  # Fills *buffer* with Float32 audio samples for the current frame,
  # mixing the beeper output with the tape's EAR signal (if playing).
  #
  # *frame_tstates* is the number of T-states this frame represents.
  # *machine_clock_hz* is the CPU clock of the emulated machine
  # (3,500,000 for 48K, 3,546,900 for 128K). Together they fix the
  # sample-per-T-state ratio, so 128K - which has both more T-states
  # per frame and a faster clock - produces the right ~881.6 samples
  # per 50 Hz frame instead of the 880.6 the 48K-only constants gave.
  #
  # Uses the persistent fractional `@sample_clock` (in T-states) to place
  # each sample at its exact position. A DC-blocking high-pass filter is
  # applied in-place so a constant beeper/tape level produces silence.
  #
  # Returns the number of samples actually written (varies per frame).
  def generate(buffer : Slice(Float32), sample_rate : Int32, # ameba:disable Metrics/CyclomaticComplexity
               frame_tstates : Int64 = Spectrum::ULA::ULA48K::TSTATES_PER_FRAME.to_i64,
               machine_clock_hz : Int32 = Spectrum::ULA::ULA48K::CLOCK_HZ,
               speed_scale : Float64 = 1.0) : Int32
    # speed_scale (set by AudioSpeedMode::RateCompress) compresses the wall-clock duration of one
    # emulator frame's worth of audio: at scale=2.0 the mixer emits half as many samples for the
    # same T-state span, so playback runs fast and pitch shifts up. AY tones scale with the same
    # factor inside Spectrum::Audio::AY#generate so all sound sources move in lockstep.
    tstates_per_sample = machine_clock_hz.to_f64 * speed_scale / sample_rate
    frame_end = (@frame_start_tstates + frame_tstates).to_f64

    # Reconstruct the absolute T-state position from the small remainder.
    sample_t = @frame_start_tstates.to_f64 + @sample_clock

    # How many whole samples fit between sample_t and the frame boundary? Truncation is intentional:
    # any leftover sub-sample time rolls into the next frame via @sample_clock, so no audio is lost.
    count = ((frame_end - sample_t) / tstates_per_sample).to_i
    count = Math.min(count, buffer.size)
    return 0 if count <= 0

    beeper_level = @frame_beeper_start
    t_idx = 0

    # Apply any transitions recorded in [@frame_start_tstates, sample_t). When @sample_clock is
    # non-zero the first output sample begins after the frame boundary, so these transitions
    # have already happened but contribute no energy to the first sample's interval.
    while t_idx < @beeper_transitions.size && @beeper_transitions[t_idx][0].to_f64 < sample_t
      beeper_level = @beeper_transitions[t_idx][1]
      t_idx += 1
    end

    # Tape audio state - local copies for the inner loop.
    tape = @tape
    tape_playing = tape ? tape.playing? : false
    tape_idx = @tape_audio_index
    tape_level = @tape_audio_level
    tape_pulse_end = @tape_audio_pulse_end
    tape_pulses = tape ? tape.pulses : nil
    tape_pulse_levels = tape ? tape.pulse_levels : nil

    count.times do |i|
      sample_end = sample_t + tstates_per_sample

      # Integrate beeper level across [sample_t, sample_end) and use the duration-weighted average
      # as this sample's value. Mirrors the box-average AY#generate already does for its
      # oscillator outputs - a pre-sampling low-pass that prevents sub-sample beeper edges from
      # aliasing into the audible band. Required for correctness at speed_scale > 1
      # (rate_compress), where multiple transitions routinely fall inside one output sample;
      # also improves fidelity at speed_scale = 1.0 for content above ~22 kHz.
      beeper_integral = 0.0
      cursor = sample_t
      while t_idx < @beeper_transitions.size && @beeper_transitions[t_idx][0].to_f64 < sample_end
        t_x = @beeper_transitions[t_idx][0].to_f64
        beeper_integral += (t_x - cursor) * (beeper_level == 1 ? BEEPER_VOLUME : -BEEPER_VOLUME)
        cursor = t_x
        beeper_level = @beeper_transitions[t_idx][1]
        t_idx += 1
      end
      beeper_integral += (sample_end - cursor) * (beeper_level == 1 ? BEEPER_VOLUME : -BEEPER_VOLUME)
      beeper_val = (beeper_integral / tstates_per_sample).to_f32

      # Advance the tape audio cursor through completed pulses. The level comes from
      # `pulse_levels[idx]` (not a toggle) so forced-LOW pause entries play correctly - toggling
      # would invert the second half of every pause.
      if tape_playing && tape_pulses && tape_pulse_levels
        t = sample_t.to_i64
        while tape_idx < tape_pulses.size && t >= tape_pulse_end
          tape_idx += 1
          if tape_idx < tape_pulses.size
            duration = tape_pulses[tape_idx]
            if duration == 0 # stop marker - stop mixing tape audio
              tape_playing = false
              break
            end
            tape_level = tape_pulse_levels[tape_idx]
            tape_pulse_end += duration
          end
        end
      end

      tape_val = tape_playing ? (tape_level ? TAPE_VOLUME : -TAPE_VOLUME) : 0.0_f32
      buffer[i] = beeper_val + tape_val
      sample_t = sample_end
    end

    # Persist tape audio cursor state.
    @tape_audio_index = tape_idx
    @tape_audio_level = tape_level
    @tape_audio_pulse_end = tape_pulse_end

    # Mix AY sound chip output (additive, before DC filter).
    if ay = @ay
      ay.generate(buffer, count, @frame_start_tstates, sample_rate, machine_clock_hz, speed_scale)
    end

    # Apply master volume scaling before the DC filter.
    vol = @master_volume
    if vol < 1.0_f32
      count.times { |i| buffer[i] *= vol }
    end

    # Normalize: keep only the small fractional remainder past frame_end.
    # This stays within ±tstates_per_sample (~79 T-states), preserving
    # Float64 precision indefinitely.
    @sample_clock = sample_t - frame_end

    # DC-blocking high-pass filter: y[n] = x[n] - x[n-1] + α * y[n-1].
    # Removes the constant offset so a steady beeper level produces silence,
    # while preserving the audible square-wave transitions.
    prev_in = @dc_filter_prev_in
    prev_out = @dc_filter_prev_out
    count.times do |i|
      x = buffer[i]
      y = x - prev_in + DC_FILTER_ALPHA * prev_out
      prev_in = x
      prev_out = y
      buffer[i] = y
    end
    @dc_filter_prev_in = prev_in
    @dc_filter_prev_out = prev_out

    count
  end

  # Resets audio state for clean transitions (e.g. leaving MAX speed mode).
  # Clears the fractional sample clock and DC-blocking filter so the next
  # frame starts fresh without pops or stale offsets.
  def reset_audio_state : Nil
    @sample_clock = 0.0
    @dc_filter_prev_in = 0.0_f32
    @dc_filter_prev_out = 0.0_f32
  end

  # Resets the tape audio cursor to its initial state.
  private def reset_tape_audio_cursor : Nil
    @tape_audio_index = 0
    @tape_audio_level = false
    @tape_audio_pulse_end = 0
    @prev_tape_playing = false
  end
end
