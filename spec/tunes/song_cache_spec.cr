require "spec"
require "file_utils"
require "../../src/tunes"
require "../../src/tunes_gui/spin_lock"
require "../../src/tunes_gui/song_cache"
require "./support/builders"

private def ym_file(dir : String, name : String) : String
  path = File.join(dir, name)
  frame = [0x10, 0x01, 0x20, 0x02, 0x30, 0x03, 0x04, 0x38, 0x0F, 0x0E, 0x0D, 0x05, 0x06, 0xFF, 0, 0]
  File.write(path, TunesSpec.ym5([frame]))
  path
end

private def in_folder(&)
  dir = File.join(Dir.tempdir, "song_cache_#{Process.pid}_#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    TunesGui::SongCache.folder = dir
    yield dir
  ensure
    TunesGui::SongCache.folder = ""
    FileUtils.rm_rf(dir)
  end
end

describe TunesGui::SongCache do
  it "gives the same song for a file that was read, until the file changes" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      first = TunesGui::SongCache.load(path, nil)
      TunesGui::SongCache.load(path, nil).should be(first)
      File.touch(path, Time.utc + 5.seconds)
      TunesGui::SongCache.load(path, nil).should_not be(first)
    end
  end

  it "keeps only the last few songs" do
    in_folder do |dir|
      paths = (0..TunesGui::SongCache::MAX_SONGS).map { |i| ym_file(dir, "#{i}.ym") }
      songs = paths.map { |path| TunesGui::SongCache.load(path, nil) }
      TunesGui::SongCache.load(paths.last, nil).should be(songs.last)
      TunesGui::SongCache.load(paths.first, nil).should_not be(songs.first)
    end
  end

  it "drops the songs when the folder changes" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      song = TunesGui::SongCache.load(path, nil)
      TunesGui::SongCache.folder = File.join(dir, "elsewhere")
      TunesGui::SongCache.folder = dir
      TunesGui::SongCache.load(path, nil).should_not be(song)
    end
  end

  it "does not keep a song of another folder" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      TunesGui::SongCache.folder = File.join(dir, "elsewhere")
      song = TunesGui::SongCache.load(path, nil)
      TunesGui::SongCache.load(path, nil).should_not be(song)
    end
  end
end

# A reader that is slow until *gate* is opened, as the Z80 run of an AY file is; it counts its readings.
private class SlowReader
  getter readings = Atomic(Int32).new(0)
  getter gate = Atomic(Bool).new(false)
  getter song : Tunes::Song

  def initialize(path : String)
    @song = Tunes::Loader.load(path)
  end

  def reader : Proc(String, Int32?, Tunes::Watch, Tunes::Song)
    ->(_path : String, _number : Int32?, watch : Tunes::Watch) do
      @readings.add(1)
      until @gate.get
        raise Tunes::Cancelled.new unless watch.call(0.5)
        sleep 1.millisecond
      end
      @song
    end
  end
end

private def asynchronously(&block : -> Tunes::Song | Exception) : Channel(Tunes::Song | Exception)
  done = Channel(Tunes::Song | Exception).new(1)
  spawn do
    done.send(begin
      block.call
    rescue ex
      ex
    end)
  end
  done
end

describe "TunesGui::SongCache of a file being read" do
  it "reads it once for the preview and the player, and the player keeps the reading when the preview moves on" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      slow = SlowReader.new(path)
      TunesGui::SongCache.reader = slow.reader
      begin
        superseded = Atomic(Bool).new(false)
        preview_keeps_going = ->(_done : Float64) { !superseded.get }
        preview = asynchronously { TunesGui::SongCache.load(path, nil, preview_keeps_going) }
        sleep 20.milliseconds
        player = asynchronously { TunesGui::SongCache.load(path, nil, ->(_done : Float64) { true }, take_over: true) }
        sleep 20.milliseconds
        superseded.set(true)
        select
        when stopped = preview.receive
          stopped.should be_a(Tunes::Cancelled)
        when timeout(1.second)
          fail "the preview was not freed"
        end
        slow.gate.set(true)
        player.receive.should be(slow.song)
        slow.readings.get.should eq(1)
      ensure
        TunesGui::SongCache.reader = TunesGui::SongCache::FILE_READER
      end
    end
  end

  it "tells the preview how far a reading is after the player took it over" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      slow = SlowReader.new(path)
      TunesGui::SongCache.reader = slow.reader
      begin
        told = Atomic(Int32).new(0)
        following = ->(_done : Float64) do
          told.add(1)
          true
        end
        preview = asynchronously { TunesGui::SongCache.load(path, nil, following) }
        sleep 20.milliseconds
        player = asynchronously { TunesGui::SongCache.load(path, nil, ->(_done : Float64) { true }, take_over: true) }
        sleep 20.milliseconds
        told_at_handover = told.get
        sleep 20.milliseconds
        told.get.should be > told_at_handover
        slow.gate.set(true)
        preview.receive.should be(slow.song)
        player.receive.should be(slow.song)
        slow.readings.get.should eq(1)
      ensure
        TunesGui::SongCache.reader = TunesGui::SongCache::FILE_READER
      end
    end
  end

  it "starts the reading again for the preview when the player stops it" do
    in_folder do |dir|
      path = ym_file(dir, "a.ym")
      slow = SlowReader.new(path)
      TunesGui::SongCache.reader = slow.reader
      begin
        preview = asynchronously { TunesGui::SongCache.load(path, nil, ->(_done : Float64) { true }) }
        sleep 20.milliseconds
        stopped = Atomic(Bool).new(false)
        keeps_going = ->(_done : Float64) { !stopped.get }
        player = asynchronously { TunesGui::SongCache.load(path, nil, keeps_going, take_over: true) }
        sleep 20.milliseconds
        stopped.set(true)
        sleep 30.milliseconds
        slow.gate.set(true)
        player.receive.should be_a(Tunes::Cancelled)
        preview.receive.should be(slow.song)
        slow.readings.get.should eq(2)
      ensure
        TunesGui::SongCache.reader = TunesGui::SongCache::FILE_READER
      end
    end
  end
end
