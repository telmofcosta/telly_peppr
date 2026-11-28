# The last few songs that were read, so a file that is previewed and then played (or the other way round) is
# read once: for an AY file a reading runs the Z80 and can take seconds.
#
# The preview thread and the loader thread both use it. It holds songs of one folder only: when the file list
# moves to another folder the songs are dropped, and a song of any other folder is not kept. A song is
# found by its file's path and modification time, and the song number asked of it.
#
# A file is read on a thread of its own, once, and whoever asks for it waits for that reading and follows its
# progress, so a worker that is waiting is free to move on to another file as soon as its request is
# replaced. The reading has an owner: the watch of the one that asked first decides whether it stops (see
# `Tunes::Watch`). The player takes the reading over, so pointing the preview at another file does not stop a
# file that is about to play. A reading stopped by its owner is started again for whoever still wants the file.
module TunesGui::SongCache
  MAX_SONGS = 3
  POLL      = 5.milliseconds

  private record Key, path : String, modified : Time, song_number : Int32?

  # A reading in progress, on its own thread.
  private class Reading
    getter key : Key
    @lock = TunesGui::SpinLock.new
    @result : (Tunes::Song | Exception)? = nil
    # How far it is, in thousandths.
    @progress = Atomic(Int32).new(0)

    def initialize(@key : Key, @owner : Tunes::Watch)
    end

    # What the reading thread calls as it goes: it records how far it is and asks the owner.
    def watch : Tunes::Watch
      ->(done : Float64) do
        @progress.set((done * 1000).to_i)
        @lock.synchronize { @owner }.call(done)
      end
    end

    def hand_over(owner : Tunes::Watch) : Nil
      @lock.synchronize { @owner = owner }
    end

    def owner?(watch : Tunes::Watch) : Bool
      @lock.synchronize { @owner == watch }
    end

    def fraction : Float64
      @progress.get / 1000.0
    end

    def result : (Tunes::Song | Exception)?
      @lock.synchronize { @result }
    end

    def finish(result : Tunes::Song | Exception) : Nil
      @lock.synchronize { @result = result }
    end
  end

  @@lock = TunesGui::SpinLock.new
  @@folder = ""
  @@songs = [] of {Key, Tunes::Song}
  @@readings = [] of Reading

  FILE_READER = ->(path : String, number : Int32?, watch : Tunes::Watch) { Tunes::Loader.load(path, number, watch) }

  # How a file is read from disk; specs put a slow one in its place.
  class_property reader : Proc(String, Int32?, Tunes::Watch, Tunes::Song) = FILE_READER

  # The folder of the file list; the songs of any other folder are dropped.
  def self.folder=(folder : String) : String
    @@lock.synchronize do
      unless folder == @@folder
        @@folder = folder
        @@songs.clear
      end
    end
    folder
  end

  # The song in *path* (see `Tunes::Loader.load`); read from the file only if it is not kept and not being
  # read. *watch* is told how far the reading is and can stop the wait, and the reading too if it owns it.
  # *take_over* is for the player: a reading in progress passes to its *watch*.
  def self.load(path : String, song_number : Int32?, watch : Tunes::Watch? = nil,
                take_over : Bool = false) : Tunes::Song
    watch ||= ->(_done : Float64) { true }
    key = File.info?(path).try { |info| Key.new(path, info.modification_time, song_number) }
    return @@reader.call(path, song_number, watch) unless key
    loop do
      reading = enter(key, path, song_number, watch)
      return reading if reading.is_a?(Tunes::Song)
      result = follow(reading, watch, take_over)
      return result if result.is_a?(Tunes::Song)
      raise result unless result.is_a?(Tunes::Cancelled) && watch.call(reading.fraction)
    end
  end

  # The kept song, or the reading of the file, which is started if there is none.
  private def self.enter(key : Key, path : String, song_number : Int32?,
                         watch : Tunes::Watch) : Tunes::Song | Reading
    @@lock.synchronize do
      if kept = @@songs.find { |song_key, _| song_key == key }
        return kept[1]
      end
      if reading = @@readings.find { |other| other.key == key }
        return reading
      end
      reading = Reading.new(key, watch)
      @@readings << reading
      Fiber::ExecutionContext::Isolated.new("song read") { read(reading, path, song_number) }
      reading
    end
  end

  private def self.read(reading : Reading, path : String, song_number : Int32?) : Nil
    result = begin
      @@reader.call(path, song_number, reading.watch)
    rescue ex
      ex
    end
    @@lock.synchronize do
      @@readings.delete(reading)
      if result.is_a?(Tunes::Song) && File.dirname(reading.key.path) == @@folder
        @@songs.reject! { |song_key, _| song_key == reading.key }
        @@songs.shift if @@songs.size >= MAX_SONGS
        @@songs << {reading.key, result}
      end
    end
    reading.finish(result)
  end

  # Waits for the reading. The owner is asked by the reading itself as it goes; anyone else is told how far it
  # is here, and leaves the wait once its watch says so, with the reading still going.
  private def self.follow(reading : Reading, watch : Tunes::Watch, take_over : Bool) : Tunes::Song | Exception
    reading.hand_over(watch) if take_over
    until result = reading.result
      unless reading.owner?(watch) || watch.call(reading.fraction)
        raise Tunes::Cancelled.new
      end
      sleep POLL
    end
    result
  end
end
