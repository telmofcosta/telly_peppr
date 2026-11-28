require "spec"
require "../../src/spectrum"

describe Spectrum::Tape::Cassette do
  describe "#add_pulse" do
    it "toggles the level for a zero-length pulse without storing one" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.add_pulse(0)
      tape.add_pulse(100)
      tape.pulses.should eq([100_i64, 100_i64])
      tape.pulse_levels.should eq([true, true])
    end

    it "leaves the level as it was after a pair of zero-length pulses" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.add_pulse(0)
      tape.add_pulse(0)
      tape.add_pulse(100)
      tape.pulse_levels.should eq([true, false])
    end
  end

  describe "#ear_bit" do
    it "returns high when not playing" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.ear_bit(0_i64).should eq(0x40_u8)
    end

    it "returns high at start of playback (first add_pulse toggles LOW→HIGH)" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.play(0_i64)
      tape.ear_bit(0_i64).should eq(0x40_u8)
    end

    it "flips level after pulse duration elapses" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.add_pulse(200)
      tape.play(0_i64)

      # During first pulse: high (toggled from initial low).
      tape.ear_bit(50_i64).should eq(0x40_u8)

      # After first pulse (100 T-states): level flips to low.
      tape.ear_bit(100_i64).should eq(0x00_u8)

      # During second pulse: still low.
      tape.ear_bit(200_i64).should eq(0x00_u8)
    end

    it "stops and returns high when all pulses consumed" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.play(0_i64)

      tape.ear_bit(100_i64).should eq(0x40_u8)
      tape.playing?.should be_false
      tape.finished?.should be_true
    end

    it "handles play starting at non-zero T-state" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.add_pulse(100)
      tape.play(1000_i64)

      # At T=1050 (50 into first pulse): high (toggled from initial low).
      tape.ear_bit(1050_i64).should eq(0x40_u8)

      # At T=1100 (first pulse done): low.
      tape.ear_bit(1100_i64).should eq(0x00_u8)
    end

    it "consumes the stop-marker sentinel so resume plays the next block" do
      # Two data pulses, then a stop marker, then a third pulse on the
      # other side of the marker. After auto-stop, pulse_index should be
      # parked at the pulse following the sentinel, not on the sentinel
      # itself - so resume() picks up on the next block.
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.add_pulse(100)
      tape.add_stop_marker
      tape.add_pulse(50)
      tape.play(0_i64)

      # Consume both real pulses, then hit the marker.
      tape.ear_bit(200_i64)
      tape.playing?.should be_false
      tape.pulse_index.should eq(3) # past the sentinel at index 2

      # Resuming continues into the post-marker pulse instead of re-stopping on the sentinel.
      tape.resume(1000_i64)
      tape.playing?.should be_true
      tape.ear_bit(1010_i64) # mid-pulse, still playing
      tape.playing?.should be_true
    end
  end

  describe "#rewind" do
    it "resets tape to beginning" do
      tape = Spectrum::Tape::Cassette.new
      tape.add_pulse(100)
      tape.play(0_i64)
      tape.ear_bit(200_i64) # consume all
      tape.finished?.should be_true

      tape.rewind
      tape.playing?.should be_false
      tape.finished?.should be_false
    end
  end
end
