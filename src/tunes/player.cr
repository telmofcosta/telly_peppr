# Plays a Song through the emulator's AY chips, and its beeper changes as the emulator's beeper.
#
# The song's writes are timed in chip clocks. Samples are generated up to each
# write, then the write is applied, so a register change is heard from its own
# time and not earlier.
class Tunes::Player
  # The beeper level and filter of the emulator (Spectrum::Audio::AudioMixer), so a tune sounds
  # as it does in Telly Peppr. How loud the beeper is next to the AY is not known: the reference
  # AY players disagree (documentation/file_formats/ay_music/ay.md).
  BEEPER_VOLUME   = Spectrum::Audio::AudioMixer::BEEPER_VOLUME
  DC_FILTER_ALPHA = Spectrum::Audio::AudioMixer::DC_FILTER_ALPHA

  getter song : Tunes::Song
  getter sample_rate : Int32
  # Jumps back to the loop point of the song at its end, if it has one.
  property? looping : Bool = false
  # Whether the beeper is heard.
  property? beeper_enabled : Bool = true

  # The positions of a channel between the speakers, from 1 to 5, as the gains of the left and right
  # speaker: 1 and 5 are one speaker only, 3 is both at full level.
  PAN_GAINS   = { {1.0_f32, 0.0_f32}, {1.0_f32, 0.5_f32}, {1.0_f32, 1.0_f32}, {0.5_f32, 1.0_f32}, {0.0_f32, 1.0_f32} }
  DEFAULT_PAN = 3

  @chips : Array(Spectrum::Audio::AY)
  @channel_masks : Array(UInt8)
  # Position between the speakers (1 to 5) of each tap: the channels of the chips, then the beeper.
  @pans : Array(Int32)
  @samples_done = 0_i64
  @next_write = 0
  @next_beeper = 0
  @beeper_high = false
  @dc_in = 0.0_f32
  @dc_out = 0.0_f32

  def initialize(@song : Tunes::Song, @sample_rate : Int32 = 44100)
    @channel_masks = Array.new(@song.chip_count, 0b111_u8)
    @pans = Array.new(tap_count, DEFAULT_PAN)
    @chips = new_chips
    seek_beeper(0_i64)
  end

  # Samples from the start to the end of the music.
  def total_samples : Int64
    samples_at(@song.length_clocks)
  end

  def finished? : Bool
    !loops? && @samples_done >= total_samples
  end

  # Samples played so far, from the start of the music (the loop point counts again after a jump).
  def position_samples : Int64
    @samples_done
  end

  def position_seconds : Float64
    @samples_done.to_f64 / @sample_rate
  end

  # Moves to *seconds* from the start (up to the end of the music). The chips get the state the
  # music has at that time.
  def seek(seconds : Float64) : Nil
    seek_samples((seconds * @sample_rate).round.to_i64)
  end

  def channel_enabled?(chip : Int32, channel : Int32) : Bool
    (@channel_masks[chip] >> channel) & 1 != 0
  end

  # Lets a channel (0 to 2) of a chip be heard or not.
  def set_channel(chip : Int32, channel : Int32, enabled : Bool) : Nil
    bit = (1_u8 << channel)
    @channel_masks[chip] = enabled ? (@channel_masks[chip] | bit) : (@channel_masks[chip] & ~bit)
    @chips[chip].channel_mask = @channel_masks[chip]
  end

  # Where a channel (0 to 2) of a chip is between the speakers, from 1 to 5 (PAN_GAINS).
  def pan(chip : Int32, channel : Int32) : Int32
    @pans[chip * 3 + channel]
  end

  def set_pan(chip : Int32, channel : Int32, position : Int32) : Nil
    @pans[chip * 3 + channel] = position.clamp(1, PAN_GAINS.size)
  end

  # Where the beeper is between the speakers, from 1 to 5 (PAN_GAINS).
  def beeper_pan : Int32
    @pans[@song.chip_count * 3]? || DEFAULT_PAN
  end

  def beeper_pan=(position : Int32) : Nil
    @pans[@song.chip_count * 3] = position.clamp(1, PAN_GAINS.size) unless @song.beeper.empty?
  end

  # Taps `render` fills: three for each chip (chip 0 A, B, C, then chip 1 ...), then one for the beeper
  # when the song has beeper changes.
  def tap_count : Int32
    @song.chip_count * 3 + (@song.beeper.empty? ? 0 : 1)
  end

  # Mixes the next *count* samples of every chip and the beeper into one mono buffer. Past the
  # end of the music the chips keep running with their last register values, and the beeper
  # keeps its last level.
  #
  # *taps*, if given, holds `tap_count` buffers of *count* samples, and gets what each channel and
  # the beeper play, muted or not. The beeper's is its level before the high-pass filter.
  def render(count : Int32, taps : Array(Slice(Float32))? = nil) : Slice(Float32)
    render_into(count, taps, nil)
  end

  # Like `render`, but in stereo: *count* pairs of left and right samples, one after the other. Each
  # channel that is heard, and the beeper, goes to the speakers by its position (`pan`).
  def render_stereo(count : Int32, taps : Array(Slice(Float32))? = nil) : Slice(Float32)
    channels = taps || Array.new(tap_count) { Slice(Float32).new(count, 0.0_f32) }
    beeper = @song.beeper.empty? ? nil : Slice(Float32).new(count, 0.0_f32)
    render_into(count, channels, beeper)
    pairs = Slice(Float32).new(count * 2, 0.0_f32)
    (@song.chip_count * 3).times do |index|
      add_panned(pairs, channels[index], @pans[index]) if channel_enabled?(index // 3, index % 3)
    end
    add_panned(pairs, beeper, beeper_pan) if beeper && beeper_enabled?
    pairs
  end

  private def add_panned(pairs : Slice(Float32), samples : Slice(Float32), position : Int32) : Nil
    left, right = PAN_GAINS[position - 1]
    samples.each_with_index do |sample, index|
      pairs[index * 2] += sample * left
      pairs[index * 2 + 1] += sample * right
    end
  end

  # Renders *count* samples. *beeper*, if given, gets what the beeper adds to the mix, heard or not.
  private def render_into(count : Int32, taps : Array(Slice(Float32))?, beeper : Slice(Float32)?) : Slice(Float32)
    buffer = Slice(Float32).new(count, 0.0_f32)
    done = 0
    while done < count
      jump_to_loop if loops? && @samples_done >= total_samples
      apply_due_writes(chip_time(@samples_done))
      run = {segment_length(count - done), 1}.max
      render_segment(buffer, taps, beeper, done, run)
      @samples_done += run
      done += run
    end
    buffer
  end

  # Whether the music jumps back at its end: looping is on and the song has a loop point before the
  # end (a loop point at or after the end is no loop: the music would never move on).
  def loops? : Bool
    return false unless looping?
    point = @song.loop_clocks
    !point.nil? && point < @song.length_clocks
  end

  private def new_chips : Array(Spectrum::Audio::AY)
    Array(Spectrum::Audio::AY).new(@song.chip_count) do |index|
      chip = Spectrum::Audio::AY.new(@song.chip_clock_hz)
      chip.channel_mask = @channel_masks[index]
      chip
    end
  end

  private def samples_at(clocks : Int64) : Int64
    (clocks * @sample_rate + @song.chip_clock_hz - 1) // @song.chip_clock_hz
  end

  # Chip clocks at the start of a sample.
  private def chip_time(sample : Int64) : Int64
    sample * @song.chip_clock_hz // @sample_rate
  end

  # Samples to generate before the next write is due or the loop point is reached, but no more
  # than *left*.
  private def segment_length(left : Int32) : Int32
    run = left.to_i64
    if @next_write < @song.writes.size
      run = {run, samples_at(@song.writes[@next_write].time) - @samples_done}.min
    end
    if loops?
      run = {run, total_samples - @samples_done}.min
    end
    run.to_i32
  end

  private def render_segment(buffer : Slice(Float32), taps : Array(Slice(Float32))?, beeper : Slice(Float32)?,
                             from : Int32, run : Int32) : Nil
    segment = Slice(Float32).new(run, 0.0_f32)
    start = chip_time(@samples_done)
    @chips.each_with_index do |chip, index|
      own = taps ? Array.new(3) { Slice(Float32).new(run, 0.0_f32) } : nil
      chip.generate(segment, run, start, @sample_rate, @song.chip_clock_hz, channel_taps: own)
      if (all = taps) && own
        3.times { |channel| own[channel].copy_to(all[index * 3 + channel] + from) }
      end
    end
    beeper_tap = taps.try { |all| all[@song.chip_count * 3]? }
    add_beeper(segment, run, beeper_tap.try(&.+(from)), beeper.try(&.+(from)))
    segment.copy_to(buffer + from)
  end

  # Adds the beeper to the next *run* samples, as the emulator's mixer does: each sample is the
  # beeper level averaged over the sample's time, and a high-pass filter takes out the constant
  # part, so a beeper that stays at one level is silent. *tap* gets the level before the filter,
  # *output* what the beeper adds, heard or not.
  private def add_beeper(segment : Slice(Float32), run : Int32, tap : Slice(Float32)?, output : Slice(Float32)?) : Nil
    changes = @song.beeper
    return if changes.empty?
    clocks_per_sample = @song.chip_clock_hz.to_f64 / @sample_rate
    run.times do |i|
      cursor = (@samples_done + i).to_f64 * clocks_per_sample
      stop = cursor + clocks_per_sample
      sum = 0.0
      while @next_beeper < changes.size && changes[@next_beeper][0] < stop
        at = changes[@next_beeper][0].to_f64
        if at > cursor
          sum += (at - cursor) * beeper_level
          cursor = at
        end
        @beeper_high = changes[@next_beeper][1]
        @next_beeper += 1
      end
      sum += (stop - cursor) * beeper_level
      input = (sum / clocks_per_sample).to_f32
      @dc_out = input - @dc_in + DC_FILTER_ALPHA * @dc_out
      @dc_in = input
      segment[i] += @dc_out if beeper_enabled?
      tap.try { |own| own[i] = input }
      output.try { |own| own[i] = @dc_out }
    end
  end

  private def beeper_level : Float64
    (@beeper_high ? BEEPER_VOLUME : -BEEPER_VOLUME).to_f64
  end

  private def apply_due_writes(chip_time : Int64) : Nil
    while @next_write < @song.writes.size && @song.writes[@next_write].time <= chip_time
      write = @song.writes[@next_write]
      chip = @chips[write.chip]
      chip.begin_frame
      chip.select_register(write.reg)
      chip.write_register(write.time, write.value)
      @next_write += 1
    end
  end

  private def jump_to_loop : Nil
    seek_samples(samples_at(@song.loop_clocks || 0_i64))
  end

  private def seek_samples(target : Int64) : Nil
    target = target.clamp(0_i64, total_samples)
    @chips = new_chips
    @next_write = 0
    @samples_done = target
    apply_due_writes(chip_time(target))
    @chips.each(&.begin_frame)
    seek_beeper(target)
  end

  # Takes the beeper level the music has at *target* samples. The filter starts settled on that
  # level, so the jump is not heard as a click.
  private def seek_beeper(target : Int64) : Nil
    changes = @song.beeper
    time = target.to_f64 * @song.chip_clock_hz / @sample_rate
    @next_beeper = changes.bsearch_index { |change| change[0] >= time } || changes.size
    @beeper_high = @next_beeper > 0 && changes[@next_beeper - 1][1]
    @dc_in = beeper_level.to_f32
    @dc_out = 0.0_f32
  end
end
