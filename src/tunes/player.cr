# Plays a Song through the emulator's AY chips.
#
# The song's writes are timed in chip clocks. Samples are generated up to each
# write, then the write is applied, so a register change is heard from its own
# time and not earlier.
class Tunes::Player
  getter song : Tunes::Song
  getter sample_rate : Int32
  # Jumps back to the loop point of the song at its end, if it has one.
  property? looping : Bool = false

  @chips : Array(Spectrum::Audio::AY)
  @channel_masks : Array(UInt8)
  @samples_done = 0_i64
  @next_write = 0

  def initialize(@song : Tunes::Song, @sample_rate : Int32 = 44100)
    @channel_masks = Array.new(@song.chip_count, 0b111_u8)
    @chips = new_chips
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

  # Lets only this channel be heard. If it already is the only one, everything is heard again.
  def solo(chip : Int32, channel : Int32) : Nil
    alone = (0...@song.chip_count).all? do |other_chip|
      3.times.all? { |other| channel_enabled?(other_chip, other) == (other_chip == chip && other == channel) }
    end
    @song.chip_count.times do |other_chip|
      3.times do |other|
        set_channel(other_chip, other, alone || (other_chip == chip && other == channel))
      end
    end
  end

  # Mixes the next *count* samples of every chip into one mono buffer. Past the
  # end of the music the chips keep running with their last register values.
  #
  # *taps*, if given, holds one buffer of *count* samples for each channel of each chip (chip 0 A,
  # B, C, then chip 1 A, B, C ...), and gets what each channel plays, muted or not.
  def render(count : Int32, taps : Array(Slice(Float32))? = nil) : Slice(Float32)
    buffer = Slice(Float32).new(count, 0.0_f32)
    done = 0
    while done < count
      jump_to_loop if loops? && @samples_done >= total_samples
      apply_due_writes(chip_time(@samples_done))
      run = {segment_length(count - done), 1}.max
      render_segment(buffer, taps, done, run)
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

  private def render_segment(buffer : Slice(Float32), taps : Array(Slice(Float32))?, from : Int32, run : Int32) : Nil
    segment = Slice(Float32).new(run, 0.0_f32)
    start = chip_time(@samples_done)
    @chips.each_with_index do |chip, index|
      own = taps ? Array.new(3) { Slice(Float32).new(run, 0.0_f32) } : nil
      chip.generate(segment, run, start, @sample_rate, @song.chip_clock_hz, channel_taps: own)
      if (all = taps) && own
        3.times { |channel| own[channel].copy_to(all[index * 3 + channel] + from) }
      end
    end
    segment.copy_to(buffer + from)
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
  end
end
