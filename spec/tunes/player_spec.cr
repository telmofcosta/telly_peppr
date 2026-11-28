require "spec"
require "../../src/tunes"

CLOCK = 1_773_400

private def write(time : Int64, reg : Int32, value : Int32, chip : Int32 = 0) : Tunes::Write
  Tunes::Write.new(time, chip.to_u8, reg.to_u8, value.to_u8)
end

private def song(writes : Array(Tunes::Write), length : Int64, chips : Int32 = 1, loop_at : Int64? = nil) : Tunes::Song
  Tunes::Song.new(writes, CLOCK, chips, length, [] of Tunes::InfoItem, loop_at)
end

# Channel A, tone only, full volume, period 100: 1773400 / (16 * 100) = 1108.4 Hz.
private def tone_a(chip : Int32 = 0) : Array(Tunes::Write)
  [write(0_i64, 0, 100, chip), write(0_i64, 1, 0, chip), write(0_i64, 8, 15, chip), write(0_i64, 7, 0x3E, chip)]
end

# Tone on at 0, silent from half a second; the music is one second long.
private def loop_writes
  tone_a + [write(CLOCK.to_i64 // 2, 8, 0)]
end

private def two_tones
  [write(0_i64, 0, 100), write(0_i64, 2, 150), write(0_i64, 8, 15), write(0_i64, 9, 15), write(0_i64, 7, 0x3C)]
end

describe Tunes::Player do
  it "plays a tone at the frequency the period gives" do
    player = Tunes::Player.new(song(tone_a, CLOCK.to_i64))
    buffer = player.render(44100)
    mid = buffer.max / 2
    edges = (1...buffer.size).count { |i| buffer[i - 1] < mid && buffer[i] >= mid }
    edges.should be_close(1108, 2)
  end

  it "applies a write from its own sample and not earlier" do
    # Volume of channel A goes to 0 at exactly half a second (886700 clocks,
    # which is sample 22050 at 44100 Hz).
    writes = tone_a + [write(CLOCK.to_i64 // 2, 8, 0)]
    buffer = Tunes::Player.new(song(writes, CLOCK.to_i64)).render(44100)
    # The tone is still sounding in the last 100 samples before the write ...
    buffer[21950, 100].any? { |sample| sample.abs > 0.001 }.should be_true
    # ... and every sample from the write on is silent.
    buffer[22050, 22050].all?(&.zero?).should be_true
  end

  it "gives the same samples however the rendering is split into calls" do
    writes = tone_a + [write(5000_i64, 0, 60), write(40_000_i64, 8, 7), write(70_000_i64, 7, 0x3F)]
    one = Tunes::Player.new(song(writes, 100_000_i64)).render(2500).to_a
    player = Tunes::Player.new(song(writes, 100_000_i64))
    parts = [] of Float32
    [333, 1, 500, 1000, 666].each { |count| parts.concat(player.render(count).to_a) }
    parts.should eq(one)
  end

  it "plays the writes of a second chip" do
    on_chip_1 = tone_a(1)
    both = Tunes::Player.new(song(on_chip_1, CLOCK.to_i64, chips: 2)).render(4410)
    only = Tunes::Player.new(song(tone_a(0), CLOCK.to_i64)).render(4410)
    both.any? { |sample| sample.abs > 0.001 }.should be_true
    both.to_a.should eq(only.to_a)
  end

  it "adds the output of two chips" do
    one = Tunes::Player.new(song(tone_a(0), CLOCK.to_i64)).render(4410)
    two = Tunes::Player.new(song(tone_a(0) + tone_a(1), CLOCK.to_i64, chips: 2)).render(4410)
    two.to_a.zip(one.to_a).each { |both, single| both.should be_close(single * 2, 1e-6) }
  end

  it "counts the samples of the music and reports when it has been played" do
    # Two PSG frames of 1/50 s: 0.04 s = 1764 samples at 44100 Hz.
    player = Tunes::Player.new(song(tone_a, 2_i64 * (CLOCK // 50)))
    player.total_samples.should eq(1764)
    player.finished?.should be_false
    player.render(1763)
    player.finished?.should be_false
    player.render(1)
    player.finished?.should be_true
  end

  describe "position and seek" do
    it "counts the samples rendered" do
      player = Tunes::Player.new(song(tone_a, CLOCK.to_i64))
      player.position_samples.should eq(0)
      player.render(441)
      player.position_samples.should eq(441)
      player.position_seconds.should eq(0.01)
    end

    # Tone on at the start, volume off at half a second.
    it "seek puts the chip in the state of the music at that time" do
      writes = tone_a + [write(CLOCK.to_i64 // 2, 8, 0)]
      player = Tunes::Player.new(song(writes, CLOCK.to_i64))
      player.seek(0.75)
      player.position_seconds.should be_close(0.75, 1e-6)
      player.render(2000).all?(&.zero?).should be_true
      player.seek(0.25)
      player.render(2000).any? { |sample| sample.abs > 0.001 }.should be_true
    end

    it "seek to 0 plays the same samples as a new player" do
      writes = tone_a + [write(5000_i64, 0, 60)]
      fresh = Tunes::Player.new(song(writes, 100_000_i64)).render(1500).to_a
      player = Tunes::Player.new(song(writes, 100_000_i64))
      player.render(900)
      player.seek(0.0)
      player.render(1500).to_a.should eq(fresh)
    end

    it "does not seek beyond the end of the music" do
      player = Tunes::Player.new(song(tone_a, CLOCK.to_i64))
      player.seek(100.0)
      player.position_samples.should eq(player.total_samples)
    end
  end

  describe "looping" do
    it "jumps back to the loop point at the end and plays on from there" do
      one = song(loop_writes, CLOCK.to_i64, loop_at: 0_i64)
      player = Tunes::Player.new(one)
      player.looping = true
      buffer = player.render(66150)                                            # 1.5 s
      buffer[44100, 22050].any? { |sample| sample.abs > 0.001 }.should be_true # the tone is back at 1 s
      player.position_samples.should eq(22050)
    end

    it "loops to a point after the start with the state of that point" do
      one = song(loop_writes, CLOCK.to_i64, loop_at: CLOCK.to_i64 * 3 // 4)
      player = Tunes::Player.new(one)
      player.looping = true
      buffer = player.render(66150)
      buffer[44100, 22050].all?(&.zero?).should be_true # looped into the silent part
      player.position_samples.should eq(33075 + 11025)  # 0.75 s plus the 0.25 s played after the wrap
    end

    it "does not loop unless asked, or when the music has no loop point" do
      plain = Tunes::Player.new(song(loop_writes, CLOCK.to_i64, loop_at: 0_i64))
      plain.render(66150)[44100, 22050].all?(&.zero?).should be_true
      no_point = Tunes::Player.new(song(loop_writes, CLOCK.to_i64))
      no_point.looping = true
      no_point.render(66150)[44100, 22050].all?(&.zero?).should be_true
      no_point.position_samples.should eq(66150)
    end

    it "treats a loop point at or after the end as no loop" do
      player = Tunes::Player.new(song(loop_writes, CLOCK.to_i64, loop_at: CLOCK.to_i64))
      player.looping = true
      player.render(88200).size.should eq(88200) # returns instead of jumping for ever
      player.finished?.should be_true
    end

    it "is never finished while it loops" do
      player = Tunes::Player.new(song(loop_writes, CLOCK.to_i64, loop_at: 0_i64))
      player.looping = true
      player.render(88200)
      player.finished?.should be_false
    end
  end

  describe "channels" do
    it "solos one channel, and a second solo of it brings everything back" do
      player = Tunes::Player.new(song(two_tones, CLOCK.to_i64, chips: 2))
      player.solo(1, 2)
      states = (0..1).flat_map { |chip| (0..2).map { |channel| player.channel_enabled?(chip, channel) } }
      states.should eq([false, false, false, false, false, true])
      player.solo(0, 1)
      states = (0..1).flat_map { |chip| (0..2).map { |channel| player.channel_enabled?(chip, channel) } }
      states.should eq([false, true, false, false, false, false])
      player.solo(0, 1)
      (0..1).each { |chip| (0..2).each { |channel| player.channel_enabled?(chip, channel).should be_true } }
    end

    it "mutes and unmutes one channel of one chip" do
      all = Tunes::Player.new(song(two_tones, CLOCK.to_i64)).render(4410)
      only_b = Tunes::Player.new(song(two_tones, CLOCK.to_i64))
      only_b.set_channel(0, 0, false)
      only_b.channel_enabled?(0, 0).should be_false
      only_b.channel_enabled?(0, 1).should be_true
      muted = only_b.render(4410)
      muted.to_a.should_not eq(all.to_a)
      only_b.set_channel(0, 0, true)
      only_b.seek(0.0)
      only_b.render(4410).to_a.should eq(all.to_a)
    end

    it "keeps a mute through a seek" do
      player = Tunes::Player.new(song(two_tones, CLOCK.to_i64))
      player.set_channel(0, 0, false)
      before = player.render(2000).to_a
      player.seek(0.0)
      player.render(2000).to_a.should eq(before)
    end

    it "gives the output of every channel of every chip next to the mix" do
      second_chip = two_tones.map { |one| write(one.time, one.reg.to_i, one.value.to_i, 1) }
      player = Tunes::Player.new(song(two_tones + second_chip, CLOCK.to_i64, chips: 2))
      taps = Array.new(6) { Slice(Float32).new(2000, 0.0_f32) }
      mix = player.render(2000, taps)
      sum = Slice(Float32).new(2000) { |i| taps.sum { |tap| tap[i] } }
      mix.each_with_index { |sample, i| sample.should be_close(sum[i], 1e-5) }
      taps[0].any? { |sample| sample > 0.001 }.should be_true
      taps[2].all?(&.zero?).should be_true # channel C of chip 0 is silent
      taps[5].all?(&.zero?).should be_true # and so is channel C of chip 1
    end
  end
end
