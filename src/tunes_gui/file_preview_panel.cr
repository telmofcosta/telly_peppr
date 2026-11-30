# The bottom part of the Files window: what the selected file says about itself.
#
# It belongs to the selected file, as the tape preview of Telly Peppr's browser does, so the keys and
# a click drive it; the mouse resting on a row does not. It sits under the list and never covers it.
# A new preview replaces the old one, which stays until the new one is ready: it appears once its file
# has been selected for DELAY (so holding a key down the list does not read every file), and what was
# read is kept, so going back to a file is instant.
class TunesGui::FilePreviewPanel
  DELAY       = 0.25
  MAX_ENTRIES =   64
  # The part of the Files window the preview takes, under the list.
  SHARE = 0.4_f32
  # A reading that takes longer than this shows how far it is, in place of the preview it will replace.
  READING_SHOWN = 0.2
  ERROR_COLOR   = LibImGui::ImVec4.new(x: 1.0_f32, y: 0.45_f32, z: 0.4_f32, w: 1.0_f32)
  HINT_COLOR    = LibImGui::ImVec4.new(x: 0.6_f32, y: 0.6_f32, z: 0.6_f32, w: 1.0_f32)

  private record Shown, path : String, preview : Tunes::FilePreview

  @cache = Hash({String, Time}, Tunes::FilePreview).new
  # Reading a file is done on a thread of its own: it can take seconds (an AY file is run on a Z80), and only
  # the file selected last matters.
  @reader = TunesGui::LatestWorker(String, Tunes::FilePreview).new("preview") do |path, watch|
    FilePreviewPanel.read(path, watch)
  end
  @requested : String? = nil
  @requested_at = Time.instant
  @selection : String? = nil
  @pending : String? = nil
  @since = Time.instant
  @shown : Shown? = nil

  # Runs on the reader's thread. A reading that was stopped gives a preview that nobody asks for: it was
  # stopped because a newer request replaced it.
  def self.read(path : String, watch : Tunes::Watch) : Tunes::FilePreview
    Tunes::FilePreview.of_song(TunesGui::SongCache.load(path, nil, watch), File.size(path))
  rescue ex : Tunes::FormatError | File::Error
    Tunes::FilePreview.new([] of Tunes::InfoItem, ex.message)
  rescue Tunes::Cancelled
    Tunes::FilePreview.new([] of Tunes::InfoItem, "stopped")
  end

  def initialize
    @reader.start
  end

  # The reading stops after the file it is on.
  def stop : Nil
    @reader.stop
  end

  # Call at the start of each frame, before the file list is drawn.
  def begin_frame : Nil
    @selection = nil
  end

  # Called by the file list for the selected row, right after the row is drawn. A folder has no preview.
  def selected(entry : Gui::FileListing::Entry) : Nil
    _, path, kind = entry
    @selection = path if kind == :file
  end

  # The height the preview takes in a Files window whose content is *height* high.
  def height_in(height : Float32) : Float32
    (height * SHARE).round
  end

  # Draws the preview in the rest of the current window, under the list.
  def draw : Nil
    LibImGui.separator
    LibImGui.begin_child("##file_preview", LibImGui::ImVec2.new(x: 0_f32, y: 0_f32), 0, 0)
    draw_content
    LibImGui.end_child
  end

  private def draw_content : Nil
    unless path = @selection
      @shown = @pending = nil
      LibImGui.text_colored(HINT_COLOR, "Select a file to see its details.".to_unsafe)
      return
    end
    if path != @pending
      @pending = path
      @since = Time.instant
    end
    preview = preview_of(path)
    @shown = Shown.new(path, preview) if preview
    if preview.nil? && reading?(path)
      draw_reading(path)
    elsif shown = @shown
      draw_preview(shown)
    end
  end

  private def draw_preview(shown : Shown) : Nil
    LibImGui.text(File.basename(shown.path).to_unsafe, nil)
    if message = shown.preview.error
      LibImGui.push_style_color(LibImGui::ImGuiCol_Text, ERROR_COLOR)
      LibImGui.push_text_wrap_pos(0_f32)
      LibImGui.text(message.to_unsafe, nil)
      LibImGui.pop_text_wrap_pos
      LibImGui.pop_style_color(1)
    else
      TunesGui::InfoTable.draw("##preview_info", shown.preview.items)
    end
  end

  private def draw_reading(path : String) : Nil
    LibImGui.text(File.basename(path).to_unsafe, nil)
    fraction = @reader.progress
    LibImGui.progress_bar(fraction.to_f32, LibImGui::ImVec2.new(x: -1_f32, y: 0_f32),
      "Reading  #{(fraction * 100).to_i} %".to_unsafe)
  end

  # Whether the selected file is being read, and for long enough to say so.
  private def reading?(path : String) : Bool
    @requested == path && @reader.busy? && Time.instant - @requested_at > READING_SHOWN.seconds
  end

  # What was read from *path*; nil until the file has been selected long enough and read.
  private def preview_of(path : String) : Tunes::FilePreview?
    key = File.info?(path).try { |info| {path, info.modification_time} }
    keep_reading
    if key && (cached = @cache[key]?)
      return cached
    end
    return if Time.instant - @since < DELAY.seconds
    unless @requested == path
      @requested = path
      @requested_at = Time.instant
      @reader.submit(path)
    end
    nil
  end

  # Takes what the reader has finished into the cache; the newest request is the only one it delivers.
  private def keep_reading : Nil
    return unless done = @reader.take
    path, preview = done
    remember(path, preview)
    @requested = nil if @requested == path
  end

  # Keeps what is known about a file, so it is not read for the preview: the song that is opened has just
  # been read, and for an AY file that can take seconds.
  def remember(path : String, preview : Tunes::FilePreview) : Nil
    key = File.info?(path).try { |info| {path, info.modification_time} }
    return unless key
    @cache.shift if @cache.size >= MAX_ENTRIES
    @cache[key] = preview
  end
end
