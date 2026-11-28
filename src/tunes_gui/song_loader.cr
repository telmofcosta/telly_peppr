# What it takes to open a song, done off the window's thread: reading the file and the music in it, what the
# file says about itself, and the notes of the piano roll. The window installs the result.
module TunesGui::SongLoader
  # *song_number* counts from 1 (AY files hold several); *reveal* asks for the file list to be put on the file.
  record Request, path : String, song_number : Int32?, reveal : Bool
  record Loaded, song : Tunes::Song, details : Tunes::FilePreview, roll : TunesGui::PianoRoll

  # A song, or the message to show when the file cannot be read.
  alias Result = Loaded | String

  # The worker that opens them, one at a time, the newest request winning.
  def self.worker : TunesGui::LatestWorker(Request, Result)
    TunesGui::LatestWorker(Request, Result).new("song loader") { |request, watch| read(request, watch) }
  end

  # A reading that was stopped gives a message that nobody asks for: it was stopped because a newer request
  # replaced it, so the worker drops the result.
  def self.read(request : Request, watch : Tunes::Watch) : Result
    number = request.song_number.try { |counted| counted - 1 }
    song = TunesGui::SongCache.load(request.path, number, watch, take_over: true)
    Loaded.new(song, Tunes::FilePreview.of_song(song, File.size(request.path)), TunesGui::PianoRoll.new(song))
  rescue ex : Tunes::FormatError | File::Error
    "#{File.basename(request.path)}: #{ex.message}"
  rescue Tunes::Cancelled
    "stopped"
  end
end
