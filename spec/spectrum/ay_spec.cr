require "spec"
require "../../src/spectrum"

# Helper: writes a register as a transition at T=0.
# Must be called after begin_frame (which clears transitions).
private def ay_write(ay : Spectrum::Audio::AY, reg : UInt8, value : UInt8)
  ay.select_register(reg)
  ay.write_register(0_i64, value)
end

# Helper: begins a frame, configures registers via block, then generates samples.
private def ay_generate(ay : Spectrum::Audio::AY, count : Int32 = 882,
                        sample_rate : Int32 = 44100, &) : Slice(Float32)
  ay.begin_frame
  yield
  buf = Slice(Float32).new(count, 0.0_f32)
  ay.generate(buf, count, 0_i64, sample_rate)
  buf
end

# Channels A and B on different tones at full volume; returns 882 mixed samples.
private def two_channels(ay : Spectrum::Audio::AY) : Slice(Float32)
  ay.begin_frame
  [{0, 100}, {2, 150}, {8, 15}, {9, 15}, {7, 0x3C}].each do |reg, value|
    ay.select_register(reg.to_u8)
    ay.write_register(0_i64, value.to_u8)
  end
  buf = Slice(Float32).new(882, 0.0_f32)
  ay.generate(buf, 882, 0_i64, 44100)
  buf
end

describe Spectrum::Audio::AY do
  describe "register file" do
    it "selects and reads back registers" do
      ay = Spectrum::Audio::AY.new
      ay.select_register(7_u8)
      ay.read_register.should eq(0_u8)
    end

    it "returns 0xFF for registers > 13" do
      ay = Spectrum::Audio::AY.new
      ay.select_register(14_u8)
      ay.read_register.should eq(0xFF_u8)
      ay.select_register(15_u8)
      ay.read_register.should eq(0xFF_u8)
    end

    it "masks tone high register to 4 bits" do
      ay = Spectrum::Audio::AY.new
      ay_generate(ay, 1) do
        ay_write(ay, 1_u8, 0xFF_u8)
      end
      ay.select_register(1_u8)
      ay.read_register.should eq(0x0F_u8)
    end
  end

  describe "tone generation" do
    it "produces non-silent output when a channel is enabled" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 0_u8, 100_u8)  # Tone period low
        ay_write(ay, 1_u8, 0_u8)    # Tone period high
        ay_write(ay, 8_u8, 15_u8)   # Channel A volume = max
        ay_write(ay, 7_u8, 0x3E_u8) # Only tone A enabled
      end
      non_zero = buf.count { |sample| sample.abs > 0.001 }
      non_zero.should be > 0
    end

    it "treats period 0 as period 1 without crashing" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 100) do
        ay_write(ay, 0_u8, 0_u8)
        ay_write(ay, 1_u8, 0_u8)
        ay_write(ay, 8_u8, 15_u8)
        ay_write(ay, 7_u8, 0x3E_u8)
      end
      buf.size.should eq(100)
    end

    it "shorter period produces more zero-crossings (higher frequency)" do
      crossings = [50, 200].map do |period|
        ay = Spectrum::Audio::AY.new
        buf = ay_generate(ay, 882) do
          ay_write(ay, 0_u8, (period & 0xFF).to_u8)
          ay_write(ay, 1_u8, (period >> 8).to_u8)
          ay_write(ay, 8_u8, 15_u8)
          ay_write(ay, 7_u8, 0x3E_u8)
        end
        count = 0
        (1...buf.size).each { |i| count += 1 if buf[i] != buf[i - 1] }
        count
      end
      crossings[0].should be > crossings[1]
    end

    it "defaults to the 128K Spectrum clock" do
      Spectrum::Audio::AY.new.clock_hz.should eq(Spectrum::Audio::AY::CLOCK_HZ)
    end

    # f_tone = clock / (16 * period), so one second of period 100 gives
    # 625 Hz at 1 MHz and 1250 Hz at 2 MHz. Counted as rising edges of the
    # output over one second.
    it "tone frequency follows the chip clock" do
      rising_edges = [1_000_000, 2_000_000].map do |clock|
        ay = Spectrum::Audio::AY.new(clock)
        buf = ay_generate(ay, 44100) do
          ay_write(ay, 0_u8, 100_u8)
          ay_write(ay, 1_u8, 0_u8)
          ay_write(ay, 8_u8, 15_u8)
          ay_write(ay, 7_u8, 0x3E_u8)
        end
        mid = buf.max / 2
        (1...buf.size).count { |i| buf[i - 1] < mid && buf[i] >= mid }
      end
      rising_edges[0].should be_close(625, 2)
      rising_edges[1].should be_close(1250, 2)
    end

    it "channels A and B are independent" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 0_u8, 100_u8)  # Channel A: period 100
        ay_write(ay, 8_u8, 15_u8)   # Channel A: max volume
        ay_write(ay, 2_u8, 200_u8)  # Channel B: period 200
        ay_write(ay, 9_u8, 15_u8)   # Channel B: max volume
        ay_write(ay, 7_u8, 0x3C_u8) # Tone A + B enabled
      end
      non_zero = buf.count { |sample| sample.abs > 0.001 }
      non_zero.should be > 0
    end
  end

  describe "noise generator" do
    it "produces output when noise is enabled" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 6_u8, 10_u8)   # Noise period
        ay_write(ay, 8_u8, 15_u8)   # Channel A volume = max
        ay_write(ay, 7_u8, 0x37_u8) # Only noise A enabled (bit 3 = 0)
      end
      non_zero = buf.count { |sample| sample.abs > 0.001 }
      non_zero.should be > 0
    end

    it "LFSR produces varying output (not stuck)" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 6_u8, 1_u8) # Fast noise
        ay_write(ay, 8_u8, 15_u8)
        ay_write(ay, 7_u8, 0x37_u8) # Noise A only
      end
      unique = buf.map { |sample| (sample * 1000).round.to_i }.to_a.uniq.size
      unique.should be > 1
    end
  end

  describe "envelope generator" do
    it "shape 0x0C (repeated sawtooth up) produces varying amplitude" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 0_u8, 100_u8)  # Tone period
        ay_write(ay, 8_u8, 0x10_u8) # Channel A: envelope mode
        ay_write(ay, 7_u8, 0x3E_u8) # Tone A only
        ay_write(ay, 11_u8, 50_u8)  # Envelope period (short)
        ay_write(ay, 12_u8, 0_u8)
        ay_write(ay, 13_u8, 0x0C_u8) # Shape: continued attack
      end
      unique = buf.map { |sample| (sample * 10000).round.to_i }.to_a.uniq.size
      unique.should be > 2
    end

    # Regression: the per-shape hold position. Per the AY-3-8910 datasheet,
    # shapes 0x00-0x07 (no Continue) always hold at 0; shape 0x09 holds at
    # 0; 0x0B and 0x0D at 15; 0x0F at 0. Earlier our logic held at the
    # "current attack mask" without flipping for end-of-cycle, inverting
    # 0x09/0x0B/0x0D/0x0F.
    it "envelope shapes hold at the correct level after the first cycle" do
      # Test each shape in turn. We drive the envelope at a fast period and
      # let it run long enough that the first cycle has clearly completed,
      # then sample the channel-A amplitude (mixed in via the envelope).
      env_period = 5_u8
      total_samples = 4096
      expected_hold_high = {
        0x00 => false, 0x01 => false, 0x02 => false, 0x03 => false,
        0x04 => false, 0x05 => false, 0x06 => false, 0x07 => false,
        0x09 => false, 0x0B => true, 0x0D => true, 0x0F => false,
      }

      expected_hold_high.each do |shape, expect_high|
        ay = Spectrum::Audio::AY.new
        ay.begin_frame
        ay.select_register(8_u8); ay.write_register(0_i64, 0x10_u8) # ch A: env mode
        ay.select_register(7_u8); ay.write_register(0_i64, 0x3E_u8) # tone A enabled
        ay.select_register(0_u8); ay.write_register(0_i64, 1_u8)    # tone period 1 (very fast)
        ay.select_register(11_u8); ay.write_register(0_i64, env_period)
        ay.select_register(12_u8); ay.write_register(0_i64, 0_u8)
        ay.select_register(13_u8); ay.write_register(0_i64, shape.to_u8)

        buf = Slice(Float32).new(total_samples, 0.0_f32)
        ay.generate(buf, total_samples, 0_i64, 44100)

        # The envelope cycle takes 16 * env_period * 16 = 1280 master clocks
        # ≈ 16μs * 1280 ≈ 20ms ≈ 882 samples. So samples 1500-4000 are well
        # past the first cycle. Take peak amplitude over the tail.
        tail = buf[1500..]
        peak = 0.0_f32
        tail.each { |sample| peak = sample if sample > peak }

        if expect_high
          peak.should be > 0.05_f32 # holding at high amplitude (15 → ~0.15 after volume)
        else
          peak.should be < 0.005_f32 # holding at 0 (silent)
        end
      end
    end

    it "writing R13 restarts the envelope" do
      ay = Spectrum::Audio::AY.new
      # First frame: decay and hold at 0.
      ay_generate(ay, 400) do
        ay_write(ay, 8_u8, 0x10_u8)
        ay_write(ay, 11_u8, 5_u8)
        ay_write(ay, 12_u8, 0_u8)
        ay_write(ay, 13_u8, 0x09_u8)
        ay_write(ay, 7_u8, 0x3E_u8)
        ay_write(ay, 0_u8, 50_u8)
      end

      # Second frame: write R13 again to restart.
      buf = ay_generate(ay, 400) do
        ay_write(ay, 13_u8, 0x09_u8)
      end
      # Should have some non-zero samples (envelope restarted from 15).
      non_zero = buf.count { |sample| sample.abs > 0.001 }
      non_zero.should be > 0
    end
  end

  describe "channel mask" do
    it "lets all three channels through by default" do
      Spectrum::Audio::AY.new.channel_mask.should eq(0b111_u8)
    end

    it "silences a channel whose bit is cleared, and leaves the others as they were" do
      both = two_channels(Spectrum::Audio::AY.new)
      only_a = Spectrum::Audio::AY.new
      only_a.channel_mask = 0b001_u8
      a = two_channels(only_a)
      only_b = Spectrum::Audio::AY.new
      only_b.channel_mask = 0b010_u8
      b = two_channels(only_b)
      none = Spectrum::Audio::AY.new
      none.channel_mask = 0_u8
      two_channels(none).all?(&.zero?).should be_true
      both.each_with_index { |sample, i| sample.should be_close(a[i] + b[i], 1e-6) }
    end
  end

  describe "channel taps" do
    it "give each channel's own output, whatever the mask" do
      ay = Spectrum::Audio::AY.new
      ay.channel_mask = 0b001_u8 # only channel A is heard
      ay.begin_frame
      [{0, 100}, {2, 150}, {8, 15}, {9, 15}, {7, 0x3C}].each do |reg, value|
        ay.select_register(reg.to_u8)
        ay.write_register(0_i64, value.to_u8)
      end
      heard = Slice(Float32).new(882, 0.0_f32)
      taps = Array.new(3) { Slice(Float32).new(882, 0.0_f32) }
      ay.generate(heard, 882, 0_i64, 44100, channel_taps: taps)
      heard.each_with_index { |sample, i| sample.should be_close(taps[0][i], 1e-6) }
      taps[1].any? { |sample| sample > 0.001 }.should be_true
      taps[2].all?(&.zero?).should be_true
    end

    it "do not change the mixed output" do
      setup = ->(ay : Spectrum::Audio::AY) do
        ay.begin_frame
        [{0, 100}, {8, 15}, {7, 0x3E}].each do |reg, value|
          ay.select_register(reg.to_u8)
          ay.write_register(0_i64, value.to_u8)
        end
      end
      plain = Spectrum::Audio::AY.new
      setup.call(plain)
      a = Slice(Float32).new(882, 0.0_f32)
      plain.generate(a, 882, 0_i64, 44100)
      tapped = Spectrum::Audio::AY.new
      setup.call(tapped)
      b = Slice(Float32).new(882, 0.0_f32)
      tapped.generate(b, 882, 0_i64, 44100, channel_taps: Array.new(3) { Slice(Float32).new(882, 0.0_f32) })
      b.to_a.should eq(a.to_a)
    end
  end

  describe "DAC table" do
    it "level 0 is silence" do
      Spectrum::Audio::AY::DAC_TABLE[0].should eq(0.0_f32)
    end

    it "level 15 is maximum" do
      Spectrum::Audio::AY::DAC_TABLE[15].should eq(1.0_f32)
    end

    it "values increase monotonically" do
      (1..15).each do |i|
        Spectrum::Audio::AY::DAC_TABLE[i].should be > Spectrum::Audio::AY::DAC_TABLE[i - 1]
      end
    end
  end

  describe "mixer register (R7)" do
    it "disabling tone produces constant output" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 100) do
        ay_write(ay, 0_u8, 100_u8)
        ay_write(ay, 8_u8, 15_u8)
        ay_write(ay, 7_u8, 0x3F_u8) # All disabled
      end
      # With everything disabled, output is constant (forced high).
      first = buf[0]
      buf.all? { |sample| (sample - first).abs < 0.0001 }.should be_true
    end

    it "enabling tone produces varying output" do
      ay = Spectrum::Audio::AY.new
      buf = ay_generate(ay, 882) do
        ay_write(ay, 0_u8, 10_u8) # Short period
        ay_write(ay, 8_u8, 15_u8)
        ay_write(ay, 7_u8, 0x3E_u8) # Tone A enabled
      end
      unique = buf.map { |sample| (sample * 10000).round.to_i }.to_a.uniq.size
      unique.should be > 1
    end
  end

  describe "begin_frame" do
    it "clears transitions" do
      ay = Spectrum::Audio::AY.new
      ay.select_register(0_u8)
      ay.write_register(100_i64, 50_u8)
      ay.begin_frame
      # Transitions should be empty now - generate produces silence
      # (default registers = all zero = no tone/noise).
      buf = Slice(Float32).new(10, 0.0_f32)
      ay.generate(buf, 10, 0_i64, 44100)
      buf.all? { |sample| sample.abs < 0.0001 }.should be_true
    end
  end
end
