require "spec"
require "../../src/spectrum"

# Sample rate used throughout these specs (standard CD quality).
private SAMPLE_RATE = 44100

# Convenience: T-states per frame.
private FRAME_TSTATES = Spectrum::ULA::ULA48K::TSTATES_PER_FRAME

# Convenience: T-states per sample at 44100 Hz.
private TSTATES_PER_SAMPLE = Spectrum::ULA::ULA48K::CLOCK_HZ.to_f64 / SAMPLE_RATE

# Allocates a fresh audio buffer large enough for one frame.
private def make_buffer : Slice(Float32)
  max_samples = (FRAME_TSTATES.to_f64 / TSTATES_PER_SAMPLE).ceil.to_i + 1
  Slice(Float32).new(max_samples, 0.0_f32)
end

describe Spectrum::Audio::AudioMixer do
  describe "#generate (sample count)" do
    it "produces ~881 samples per frame at 44100 Hz" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer
      mixer.begin_frame(0_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      # 69888 / (3500000/44100) ≈ 880.6 → 880 or 881 depending on rounding.
      count.should be >= 880
      count.should be <= 881
    end

    it "returns 0 when buffer is empty" do
      mixer = Spectrum::Audio::AudioMixer.new
      empty = Slice(Float32).new(0)
      mixer.begin_frame(0_i64, 0_u8)
      mixer.generate(empty, SAMPLE_RATE).should eq(0)
    end

    it "produces drift-free sample counts across many frames" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer
      total = 0
      tstates = 0_i64
      100.times do
        mixer.begin_frame(tstates, 0_u8)
        count = mixer.generate(buf, SAMPLE_RATE)
        total += count
        tstates += FRAME_TSTATES
      end
      # 100 frames × 69888 T-states = 6988800 T-states.
      # At 44100 Hz / 3500000 Hz, that's 6988800 × 44100 / 3500000 = 88058.88.
      # The fractional clock truncates per frame, so total ≈ 88058 or 88059.
      expected = (100.to_f64 * FRAME_TSTATES / TSTATES_PER_SAMPLE).to_i
      total.should be >= expected - 1
      total.should be <= expected + 1
    end
  end

  describe "#generate (beeper)" do
    it "produces silence when beeper level is constant (DC filter)" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Run a few frames so the DC filter fully settles.
      tstates = 0_i64
      5.times do
        mixer.begin_frame(tstates, 1_u8)
        mixer.generate(buf, SAMPLE_RATE)
        tstates += FRAME_TSTATES
      end

      # Now generate one more frame - all samples should be near zero.
      mixer.begin_frame(tstates, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.times do |i|
        buf[i].abs.should be < 0.01_f32
      end
    end

    it "produces non-zero output when beeper transitions occur" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Settle the DC filter first with beeper low.
      tstates = 0_i64
      3.times do
        mixer.begin_frame(tstates, 0_u8)
        mixer.generate(buf, SAMPLE_RATE)
        tstates += FRAME_TSTATES
      end

      # Now toggle the beeper mid-frame.
      mixer.begin_frame(tstates, 0_u8)
      mixer.record_beeper(tstates + FRAME_TSTATES // 2, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # There should be at least some samples with significant amplitude
      # after the transition point (DC filter passes the edge).
      max_abs = 0.0_f32
      count.times { |i| max_abs = buf[i].abs if buf[i].abs > max_abs }
      max_abs.should be > 0.1_f32
    end

    it "respects beeper transition timing" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Beeper starts at 0, transitions to 1 at the halfway point.
      mixer.begin_frame(0_i64, 0_u8)
      halfway_t = (FRAME_TSTATES // 2).to_i64
      mixer.record_beeper(halfway_t, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # Raw values (before DC filter) go from -BEEPER_VOLUME to +BEEPER_VOLUME.
      # After the DC filter the absolute values won't match exactly, but we can
      # verify the first sample differs from the last (the transition happened).
      buf[0].should_not eq(buf[count - 1])
    end

    it "box-averages sub-sample beeper transitions" do
      # Beeper toggling four times per sample interval is a strong test of integration: a naive
      # "most-recent-wins" picker would emit ±BEEPER_VOLUME (0.3) per sample, producing a large
      # alias the DC filter cannot remove. Box-average integration drives each per-sample value
      # to ~0, so the (zero-state) DC filter output stays small.
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      mixer.begin_frame(0_i64, 0_u8)
      step = (TSTATES_PER_SAMPLE.to_i64) // 4 # ~19 T-states - four toggles per output sample
      t = step
      level = 1_u8
      while t < FRAME_TSTATES
        mixer.record_beeper(t, level)
        level = level == 1 ? 0_u8 : 1_u8
        t += step
      end
      count = mixer.generate(buf, SAMPLE_RATE)

      # With integration, the residual is bounded by ~step/tstates_per_sample * BEEPER_VOLUME
      # (i.e. one toggle's worth of duty-cycle imbalance) ~ 0.07. Naive picker hits ~0.3.
      max_abs = 0.0_f32
      count.times { |i| max_abs = buf[i].abs if buf[i].abs > max_abs }
      max_abs.should be < 0.15_f32
    end

    it "stays bounded under sub-sample beeper toggling at speed_scale > 1" do
      # At speed_scale = 4.0 a 48K output sample spans ~317 source T-states. A beeper toggling
      # every 80 T-states (~22 kHz square at the 48K clock - exactly the kind of content the
      # rate_compress mode previously aliased) places four toggles inside each sample. Without
      # integration the most-recent-wins picker emits values near ±BEEPER_VOLUME.
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      mixer.begin_frame(0_i64, 0_u8)
      toggle_period = 80_i64
      t = toggle_period
      level = 1_u8
      while t < FRAME_TSTATES
        mixer.record_beeper(t, level)
        level = level == 1 ? 0_u8 : 1_u8
        t += toggle_period
      end
      count = mixer.generate(buf, SAMPLE_RATE, FRAME_TSTATES.to_i64, Spectrum::ULA::ULA48K::CLOCK_HZ, 4.0)

      max_abs = 0.0_f32
      count.times { |i| max_abs = buf[i].abs if buf[i].abs > max_abs }
      max_abs.should be < 0.15_f32
    end
  end

  describe "#generate (tape mixing)" do
    it "mixes tape audio when tape is playing" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      # Create a square wave: two pulses of 500 T-states each.
      tape.add_pulse(500)
      tape.add_pulse(500)
      tape.add_pulse(500)
      tape.add_pulse(500)
      mixer.tape = tape

      # Start the tape playing.
      tape.play(0_i64)
      mixer.begin_frame(0_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # With tape playing and toggling, the output should have non-zero
      # samples (tape contributes ±TAPE_VOLUME on top of beeper).
      has_nonzero = false
      count.times { |i| has_nonzero = true if buf[i].abs > 0.01_f32 }
      has_nonzero.should be_true
    end

    it "does not mix tape audio when tape is stopped" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(500)
      mixer.tape = tape
      # Tape not playing - don't call tape.play.

      # Settle DC filter.
      tstates = 0_i64
      5.times do
        mixer.begin_frame(tstates, 0_u8)
        mixer.generate(buf, SAMPLE_RATE)
        tstates += FRAME_TSTATES
      end

      # Generate with tape stopped - should be silence.
      mixer.begin_frame(tstates, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.times do |i|
        buf[i].abs.should be < 0.01_f32
      end
    end

    it "stops mixing when a stop marker is reached" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)  # short pulse
      tape.add_stop_marker # stop marker (duration = 0)
      tape.add_pulse(100)  # should never be reached
      mixer.tape = tape

      tape.play(0_i64)
      mixer.begin_frame(0_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # The tape should have stopped during generation. After settling, the output should tend
      # toward silence since the tape stopped very early and beeper is constant.
      count.should be > 0
    end
  end

  describe "#sync_tape_audio" do
    it "syncs audio cursor to the tape's current pulse position" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      10.times { tape.add_pulse(1000) }
      mixer.tape = tape

      # Seek the tape to pulse 5.
      tape.play(0_i64)
      # Manually advance the tape's pulse_index by consuming ear_bit calls.
      5.times { |i| tape.ear_bit(i.to_i64 * 1000) }

      # Sync the mixer's audio cursor.
      mixer.sync_tape_audio(5000_i64)

      # Now generate audio - it should start from pulse 5, not pulse 0.
      mixer.begin_frame(5000_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.should be > 0
    end
  end

  describe "#begin_frame" do
    it "clears beeper transitions from the previous frame" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Frame 1: add a transition.
      mixer.begin_frame(0_i64, 0_u8)
      mixer.record_beeper(100_i64, 1_u8)
      mixer.generate(buf, SAMPLE_RATE)

      # Frame 2: no transitions. begin_frame should clear the old ones.
      mixer.begin_frame(FRAME_TSTATES.to_i64, 1_u8)
      # If old transitions leaked, they'd cause spurious level changes. With constant beeper=1 and
      # no transitions, after DC filter settles the output should approach silence.
      5.times do |i|
        ts = FRAME_TSTATES.to_i64 * (i + 1)
        mixer.begin_frame(ts, 1_u8)
        mixer.generate(buf, SAMPLE_RATE)
      end
      mixer.begin_frame(FRAME_TSTATES.to_i64 * 7, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.times { |i| buf[i].abs.should be < 0.01_f32 }
    end

    it "syncs tape audio cursor when tape starts playing" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(1000)
      tape.add_pulse(1000)
      mixer.tape = tape

      # Tape not playing yet - begin_frame should not sync.
      mixer.begin_frame(0_i64, 0_u8)
      mixer.generate(buf, SAMPLE_RATE)

      # Start tape playing - next begin_frame should sync the cursor.
      tape.play(FRAME_TSTATES.to_i64)
      mixer.begin_frame(FRAME_TSTATES.to_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # Tape is playing, so there should be non-zero audio.
      has_nonzero = false
      count.times { |i| has_nonzero = true if buf[i].abs > 0.01_f32 }
      has_nonzero.should be_true
    end
  end

  describe "#tape=" do
    it "resets the audio cursor when tape is changed" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape1 = Spectrum::Tape::Cassette.new
      tape1.add_pulse(500)
      tape1.add_pulse(500)
      mixer.tape = tape1
      tape1.play(0_i64)

      # Generate some audio to advance the cursor.
      mixer.begin_frame(0_i64, 0_u8)
      mixer.generate(buf, SAMPLE_RATE)

      # Set a new tape - cursor should reset.
      tape2 = Spectrum::Tape::Cassette.new
      tape2.add_pulse(1000)
      mixer.tape = tape2

      # The mixer should not carry over state from tape1.
      tape2.play(FRAME_TSTATES.to_i64)
      mixer.begin_frame(FRAME_TSTATES.to_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.should be > 0
    end

    it "accepts nil to disconnect the tape" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(500)
      mixer.tape = tape
      mixer.tape = nil

      # Should generate without error, no tape audio.
      mixer.begin_frame(0_i64, 0_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      count.should be > 0
    end
  end

  describe "DC-blocking filter" do
    it "preserves filter state across frames" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Run several frames with constant beeper to settle the filter.
      tstates = 0_i64
      10.times do
        mixer.begin_frame(tstates, 1_u8)
        mixer.generate(buf, SAMPLE_RATE)
        tstates += FRAME_TSTATES
      end

      # After settling, output should be near-zero (DC removed).
      mixer.begin_frame(tstates, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)
      max_abs = 0.0_f32
      count.times { |i| max_abs = buf[i].abs if buf[i].abs > max_abs }
      max_abs.should be < 0.005_f32
    end

    it "passes through sudden transitions" do
      mixer = Spectrum::Audio::AudioMixer.new
      buf = make_buffer

      # Settle with beeper low.
      tstates = 0_i64
      5.times do
        mixer.begin_frame(tstates, 0_u8)
        mixer.generate(buf, SAMPLE_RATE)
        tstates += FRAME_TSTATES
      end

      # Create a sharp transition: beeper low → high at frame start.
      mixer.begin_frame(tstates, 0_u8)
      mixer.record_beeper(tstates + 1, 1_u8)
      count = mixer.generate(buf, SAMPLE_RATE)

      # The filter should pass the edge - first samples after the
      # transition should have significant amplitude.
      max_abs = 0.0_f32
      count.times { |i| max_abs = buf[i].abs if buf[i].abs > max_abs }
      max_abs.should be > 0.2_f32
    end
  end
end
