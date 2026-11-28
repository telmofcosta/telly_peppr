# A floating window beside a file of the file list, showing what the file says about itself.
#
# It belongs to the selected file, as the tape preview of Telly Peppr's browser does, so the keys and
# a click drive it. A file under the mouse takes it over, and the window goes back to the selected file
# when the mouse leaves. Only one window exists, so a new preview replaces the old one, which stays
# until the new one is ready: it appears once its file has been pointed at for DELAY (so sweeping down
# the list does not read every file), and what was read is kept, so going back to a file is instant.
#
# The window never covers the row it belongs to: it sits just above or just below it, to the right of
# the list. Moving down the list puts it above the row and moving up puts it below, so it stays clear
# of the rows the selection is heading for; it takes the other side when the preferred one is too small.
class TunesGui::FilePreviewPanel
  DELAY       =    0.25
  WIDTH       = 460_f32
  ANCHOR_GAP  =   2_f32
  MAX_ENTRIES =      64
  # A reading that takes longer than this shows how far it is, in place of the preview it will replace.
  READING_SHOWN = 0.2
  ERROR_COLOR   = LibImGui::ImVec4.new(x: 1.0_f32, y: 0.45_f32, z: 0.4_f32, w: 1.0_f32)

  # A file row of the list and where it is on screen; *right* is where the list ends.
  private record Target, path : String, top : Float32, bottom : Float32, right : Float32
  private record Shown, target : Target, preview : Tunes::FilePreview

  @cache = Hash({String, Time}, Tunes::FilePreview).new
  # Reading a file is done on a thread of its own: it can take seconds (an AY file is run on a Z80), and only
  # the file pointed at last matters.
  @reader = TunesGui::LatestWorker(String, Tunes::FilePreview).new("preview") do |path, watch|
    FilePreviewPanel.read(path, watch)
  end
  @requested : String? = nil
  @requested_at = Time.instant
  @hover : Target? = nil
  @selection : Target? = nil
  @pending : String? = nil
  @since = Time.instant
  @shown : Shown? = nil
  @previous_index = 0
  @above = false
  # Height of the window as last drawn, to tell whether it fits on a side of the row.
  @height = 300_f32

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
    @hover = nil
    @selection = nil
  end

  # Called by the file list for the row under the mouse, right after the row is drawn.
  # *right* is the screen x where the list ends, which is where the window goes.
  def hovered(entry : Gui::FileListing::Entry, right : Float32) : Nil
    @hover = target_of(entry, right)
  end

  # Called by the file list for the selected row (number *index* in the list), right after the row is drawn.
  def selected(entry : Gui::FileListing::Entry, right : Float32, index : Int32) : Nil
    if index != @previous_index
      @above = index > @previous_index
      @previous_index = index
    end
    @selection = target_of(entry, right)
  end

  def draw : Nil
    unless target = @hover || @selection
      @shown = @pending = nil
      return
    end
    if target.path != @pending
      @pending = target.path
      @since = Time.instant
    end
    preview = preview_of(target.path)
    @shown = Shown.new(target, preview) if preview
    if preview.nil? && reading?(target.path)
      draw_reading(target)
    elsif shown = @shown
      draw_window(shown)
    end
  end

  private def target_of(entry : Gui::FileListing::Entry, right : Float32) : Target?
    _, path, kind = entry
    return unless kind == :file
    row_min = LibImGui.get_item_rect_min
    row_max = LibImGui.get_item_rect_max
    Target.new(path, row_min.y, row_max.y, right)
  end

  # The window of the preview, beside the row of *target*; the block draws what is in it.
  private def window(target : Target, & : ->) : Nil
    place(target)
    flags = LibImGui::ImGuiWindowFlags_NoTitleBar | LibImGui::ImGuiWindowFlags_NoResize |
            LibImGui::ImGuiWindowFlags_NoMove | LibImGui::ImGuiWindowFlags_NoCollapse |
            LibImGui::ImGuiWindowFlags_NoSavedSettings | LibImGui::ImGuiWindowFlags_NoFocusOnAppearing |
            LibImGui::ImGuiWindowFlags_NoDocking | LibImGui::ImGuiWindowFlags_AlwaysAutoResize
    if LibImGui.begin_window("##file_preview", Pointer(Bool).null, flags)
      @height = LibImGui.get_window_height
      LibImGui.text(File.basename(target.path).to_unsafe, nil)
      LibImGui.separator
      yield
    end
    LibImGui.end_window
  end

  private def draw_window(shown : Shown) : Nil
    window(shown.target) do
      if message = shown.preview.error
        LibImGui.push_style_color(LibImGui::ImGuiCol_Text, ERROR_COLOR)
        LibImGui.push_text_wrap_pos(WIDTH - 16_f32)
        LibImGui.text(message.to_unsafe, nil)
        LibImGui.pop_text_wrap_pos
        LibImGui.pop_style_color(1)
      else
        TunesGui::InfoTable.draw("##preview_info", shown.preview.items)
      end
    end
  end

  private def draw_reading(target : Target) : Nil
    window(target) do
      fraction = @reader.progress
      LibImGui.progress_bar(fraction.to_f32, LibImGui::ImVec2.new(x: -1_f32, y: 0_f32),
        "Reading  #{(fraction * 100).to_i} %".to_unsafe)
    end
  end

  # Whether the file pointed at is being read, and for long enough to say so.
  private def reading?(path : String) : Bool
    @requested == path && @reader.busy? && Time.instant - @requested_at > READING_SHOWN.seconds
  end

  # What was read from *path*; nil until the file has been pointed at long enough and read.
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

  # To the right of the list, just above or just below the row (see the header), clamped to the screen.
  private def place(target : Target) : Nil
    viewport = LibImGui.get_main_viewport.as(LibImGui::ImGuiViewport*).value
    left = viewport.work_pos.x
    right = viewport.work_pos.x + viewport.work_size.x
    x = {target.right + ANCHOR_GAP, right - WIDTH}.min
    x = left if x < left
    above_y = target.top - ANCHOR_GAP
    below_y = target.bottom + ANCHOR_GAP
    fits_above = above_y - @height >= viewport.work_pos.y
    fits_below = below_y + @height <= viewport.work_pos.y + viewport.work_size.y
    use_above = @above ? (fits_above || !fits_below) : (!fits_below && fits_above)
    LibImGui.set_next_window_pos(LibImGui::ImVec2.new(x: x, y: use_above ? above_y : below_y),
      LibImGui::ImGuiCond_Always, LibImGui::ImVec2.new(x: 0_f32, y: use_above ? 1_f32 : 0_f32))
    LibImGui.set_next_window_size_constraints(LibImGui::ImVec2.new(x: WIDTH, y: 0_f32),
      LibImGui::ImVec2.new(x: WIDTH, y: 100_000_f32), Pointer(Void).null, Pointer(Void).null)
  end
end
