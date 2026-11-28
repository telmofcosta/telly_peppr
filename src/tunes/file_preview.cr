# Everything that can be told about a music file without playing it, for the
# preview beside the file list: what the loader read from the file, then the
# facts worked out from the song.
class Tunes::FilePreview
  getter items : Array(Tunes::InfoItem)
  # Why the file could not be read, when it could not.
  getter error : String?

  def initialize(@items : Array(Tunes::InfoItem), @error : String? = nil)
  end

  # *watch* is told how far a slow file is, and can stop it (see `Tunes::Watch`).
  def self.of(path : String, watch : Tunes::Watch? = nil) : self
    of_song(Tunes::Loader.load(path, nil, watch), File.size(path))
  rescue ex : Tunes::FormatError | File::Error
    new([] of Tunes::InfoItem, ex.message)
  end

  # The same facts for a song that is already loaded from a file of *size* bytes.
  def self.of_song(song : Tunes::Song, size : Int64) : self
    new(song.info + facts(song, size))
  end

  # The loop is only listed when the file's own information does not already say it.
  private def self.facts(song : Tunes::Song, size : Int64) : Array(Tunes::InfoItem)
    labels = song.info.map(&.label)
    facts = [Tunes::InfoItem.new("Length", "#{clock(song.length_seconds)} (#{"%.2f" % song.length_seconds} s)")]
    unless labels.any?(&.starts_with?("Loop")) || (point = song.loop_clocks).nil?
      facts << Tunes::InfoItem.new("Loop from", "#{"%.2f" % (point.to_f64 / song.chip_clock_hz)} s")
    end
    facts << Tunes::InfoItem.new("Chips", song.chip_count.to_s) unless labels.includes?("Chips")
    facts << Tunes::InfoItem.new("Register writes", song.writes.size.to_s)
    facts << Tunes::InfoItem.new("File size", "#{size} bytes")
  end

  private def self.clock(seconds : Float64) : String
    total = seconds.round.to_i
    "#{total // 60}:#{(total % 60).to_s.rjust(2, '0')}"
  end
end
