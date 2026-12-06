# Telly Tunes entry point: a player for AY/YM music files.
#
#   telly-tunes [--song N] [FILE]          open the window (drop a file on it to play)
#   telly-tunes --info FILE
#   telly-tunes --render OUT.wav [--seconds N] [--sample-rate HZ] [--song N] FILE
#
# Formats: see documentation/file_formats/ay_music/.

require "option_parser"
require "./src/tunes_gui"
require "./src/config/win7_timer"

USAGE = <<-USAGE

  Examples:
    telly-tunes tune.psg                           # open the window and play the file
    telly-tunes --info tune.psg                    # show what the file says
    telly-tunes --render tune.wav tune.psg         # write the music as a WAV file
    telly-tunes --render tune.wav --seconds 30 tune.psg
    telly-tunes --render two.wav --song 2 collection.ay   # the second song of an AY file
  USAGE

info_only = false
render_path : String? = nil
seconds : Float64? = nil
song_number : Int32? = nil
sample_rate = 44100
file_path : String? = nil

parser = OptionParser.new do |options|
  options.banner = "Usage: telly-tunes [options] FILE"
  options.on("--info", "Print what the file says about itself") { info_only = true }
  options.on("--render PATH", "Render the music to a stereo 16-bit WAV file") { |v| render_path = v }
  options.on("--seconds N", "Length to render (default: the length of the music)") { |v| seconds = v.to_f64 }
  options.on("--sample-rate HZ", "Sample rate of the WAV file (default 44100)") { |v| sample_rate = v.to_i }
  options.on("--song N", "Song to play in a file that holds several, from 1 (AY files)") { |v| song_number = v.to_i }
  options.on("-h", "--help", "Show this help") do
    puts options
    puts USAGE
    exit
  end
  options.unknown_args { |args| file_path = args.first? }
end
parser.parse

path = file_path
if !info_only && render_path.nil?
  begin
    TunesGui::App.new(path, song_number).run
  rescue ex
    # The class and message first: the trace comes second, and printing it has failed before.
    STDERR.puts "Telly Tunes: #{ex.class}: #{ex.message}"
    STDERR.puts ex.inspect_with_backtrace
    exit 1
  end
  exit
end
if path.nil?
  STDERR.puts parser
  STDERR.puts USAGE
  exit 1
end

begin
  song = Tunes::Loader.load(path, song_number.try { |number| number - 1 })

  if info_only
    song.info.each do |item|
      puts "#{item.label}: #{item.value}#{item.assumed ? " (assumed: not stored in the file)" : ""}"
    end
    puts "Length: #{"%.3f" % song.length_seconds} s"
  end

  if wav_path = render_path
    player = Tunes::Player.new(song, sample_rate)
    limit = seconds
    count = limit ? (limit * sample_rate).round.to_i : player.total_samples.to_i
    File.open(wav_path, "w") { |file| Tunes::WAV.write(file, player.render_stereo(count), sample_rate, 2) }
    STDERR.puts "#{wav_path}: #{count} samples at #{sample_rate} Hz"
  end
rescue ex : Tunes::FormatError | File::Error
  STDERR.puts "telly-tunes: #{ex.message}"
  exit 1
end
