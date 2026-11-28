# Renders the music on its own thread and keeps the audio device fed, so the sound does
# not depend on the window loop: while the window is being resized the OS stops that loop.
#
# The thread and the window share the player and the scope history, so every use of them
# from the window goes through `synchronize`, a lock that does not park the window loop.
# Sound goes through a ring buffer on the audio thread; the feeder tops it up to
# *buffer_seconds*, so what is heard trails what the player has rendered by what is
# still in the buffer.
class TunesGui::AudioFeeder
  INTERVAL = 5.milliseconds

  @lock = TunesGui::SpinLock.new
  @player : Tunes::Player? = nil
  @scopes : TunesGui::Scopes? = nil
  @playing = false
  @volume = 80
  @ended = false
  @running = true
  @thread : Fiber::ExecutionContext::Isolated? = nil

  def initialize(@audio : Gui::Audio, @sample_rate : Int32, @buffer_seconds : Float64)
  end

  def start : Nil
    @thread = Fiber::ExecutionContext::Isolated.new("audio") { run }
  end

  def stop : Nil
    @lock.synchronize { @running = false }
    @thread.try(&.wait)
  end

  # Runs the block with the player and the scope history safe from the feeding thread.
  def synchronize(& : -> T) : T forall T
    @lock.synchronize { yield }
  end

  # Starts playing a new song from its start.
  def play(player : Tunes::Player, scopes : TunesGui::Scopes) : Nil
    @lock.synchronize do
      @player = player
      @scopes = scopes
      @playing = true
      @ended = false
    end
  end

  def playing? : Bool
    @lock.synchronize { @playing }
  end

  def playing=(value : Bool) : Nil
    @lock.synchronize { @playing = value }
  end

  def volume=(percent : Int32) : Nil
    @lock.synchronize { @volume = percent }
  end

  # True once, after the music has been played to its end and the buffer has drained.
  def take_ended : Bool
    @lock.synchronize do
      ended = @ended
      @ended = false
      ended
    end
  end

  # An error while rendering stops the music and is reported, instead of ending the thread: an isolated
  # thread that ends with an error raises it again in `stop`, long after, when the window is closed.
  private def run : Nil
    while @lock.synchronize { @running }
      begin
        @lock.synchronize { feed }
      rescue ex
        @lock.synchronize { @playing = false }
        STDERR.puts "Telly Tunes: the audio thread stopped the music:"
        STDERR.puts ex.inspect_with_backtrace
      end
      sleep INTERVAL
    end
  end

  # Called with the lock held.
  private def feed : Nil
    player = @player
    return unless player && @playing
    need = (@buffer_seconds * @sample_rate).to_i - @audio.available_samples
    unless player.loops?
      need = {need.to_i64, player.total_samples - player.position_samples}.min.to_i
    end
    if need > 0
      taps = Array.new(player.song.chip_count * 3) { Slice(Float32).new(need) }
      samples = player.render(need, taps)
      @scopes.try(&.history.push(taps, need))
      gain = (@volume / 100.0_f32) ** 2
      samples.map! { |sample| sample * gain }
      @audio.push(samples.to_unsafe, need)
    elsif player.finished? && @audio.available_samples == 0
      @playing = false
      @ended = true
    end
  end
end
