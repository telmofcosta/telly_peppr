# The Telly Tunes window: a dockspace holding the player (transport, scopes, piano
# roll, file information) and a file list that can be closed and opened again from
# the View menu.
#
# Sound goes through a ring buffer on the audio thread. Each frame the window
# tops the buffer up to BUFFER_SECONDS, so what is heard trails what the player
# has rendered by what is still in the buffer; the position shown allows for it.
class TunesGui::App
  SAMPLE_RATE    = 44100
  BUFFER_SECONDS =  0.15
  SEEK_STEP      =   5.0
  # A load shows its progress once it has taken this long.
  LOADING_SHOWN = 0.2

  INITIAL_W = 1100
  INITIAL_H =  760

  PLAYER_TITLE  = "Player"
  FILES_TITLE   = "Files"
  DETAILS_TITLE = "Music details"
  DETAILS_WIDTH = 460_f32
  # Share of the width the file list gets in the first layout, and of what is left the details get.
  FILES_SHARE   = 0.28_f32
  DETAILS_SHARE =  0.5_f32

  FONT_PATH = File.join(Config::Paths.fonts_dir, "UI.ttf")
  FONT_SIZE = 16.0_f32
  # UInt32 because the vendored cimgui is built with IMGUI_USE_WCHAR32.
  GLYPH_RANGES = StaticArray[0x0020_u32, 0x10FFFF_u32, 0_u32]

  ERROR_COLOR = LibImGui::ImVec4.new(x: 1.0_f32, y: 0.45_f32, z: 0.4_f32, w: 1.0_f32)

  @@dropped_path : String? = nil
  @@instance : App? = nil

  # The GLFW drop callback cannot capture, so it leaves the path here.
  def self.dropped_path=(path : String) : Nil
    @@dropped_path = path
  end

  def self.consume_dropped_path : String?
    path = @@dropped_path
    @@dropped_path = nil
    path
  end

  # Called from the window's refresh callback, which the OS keeps calling while the window is
  # resized, when the run loop does not get to draw.
  def self.redraw_during_resize : Nil
    @@instance.try(&.redraw)
  end

  @window : Pointer(Void)
  @window_thread = Thread.current
  @audio : Gui::Audio
  @feeder : TunesGui::AudioFeeder
  # Songs are opened on a thread of their own, the newest request winning; *@loading* is the name of the file
  # being opened, if any.
  @loader = TunesGui::SongLoader.worker
  @loading : String? = nil
  @loading_since = Time.instant
  @player : Tunes::Player? = nil
  @song : Tunes::Song? = nil
  @roll : TunesGui::PianoRoll? = nil
  @scopes : TunesGui::Scopes? = nil
  @details : Tunes::FilePreview? = nil
  @name = ""
  @path : String? = nil
  @files : Gui::FileList
  @preview = TunesGui::FilePreviewPanel.new
  @settings : TunesGui::Settings
  @ini_path : String
  @error : String? = nil
  @looping = false
  @volume = 80_i32
  @shown_position = 0.0_f32

  def initialize(path : String?, @song_number : Int32? = nil)
    abort "GLFW init failed" if LibGLFW.init == 0
    LibGLFW.window_hint(LibGLFW::CLIENT_API, LibGLFW::OPENGL_API)
    LibGLFW.window_hint(LibGLFW::CONTEXT_VERSION_MAJOR, 3)
    LibGLFW.window_hint(LibGLFW::CONTEXT_VERSION_MINOR, 2)
    LibGLFW.window_hint(LibGLFW::OPENGL_PROFILE, LibGLFW::OPENGL_CORE_PROFILE)
    LibGLFW.window_hint(LibGLFW::OPENGL_FORWARD_COMPAT, LibGLFW::TRUE)
    @window = LibGLFW.create_window(INITIAL_W, INITIAL_H, "Telly Tunes".to_unsafe, nil, nil)
    abort "GLFW window failed" if @window.null?
    LibGLFW.make_context_current(@window)
    LibGLFW.swap_interval(1)
    @settings = TunesGui::Settings.load
    restore_window_geometry
    @ini_path = TunesGui::Settings.ini_path
    Dir.mkdir_p(TunesGui::Settings.dir)
    start_dir = @settings.dir.try { |saved| saved if Dir.exists?(saved) } || default_start_dir
    @files = Gui::FileList.new(start_dir, Tunes::Loader::EXTENSIONS)
    @files.on_selected_row = ->(entry : Gui::FileListing::Entry) { @preview.selected(entry) }
    init_imgui
    @audio = Gui::Audio.new(SAMPLE_RATE, 2)
    @feeder = TunesGui::AudioFeeder.new(@audio, SAMPLE_RATE, BUFFER_SECONDS)
    @feeder.start
    @loader.start
    @@instance = self
    load(path, reveal: true) if path
  end

  def redraw : Nil
    draw_frame
  end

  # A file the OS opened with the app (Finder double-click or "Open With", Dock drop) is
  # loaded like a dropped one.
  private def poll_os_open_file : Nil
    {% if flag?(:darwin) %}
      if opened = LibMacOpen.take
        App.dropped_path = String.new(opened)
      end
    {% end %}
  end

  def run : Nil
    while LibGLFW.window_should_close(@window) == 0
      LibGLFW.poll_events
      poll_os_open_file
      if dropped = App.consume_dropped_path
        load(dropped, reveal: true)
      end
      if picked = @files.take_picked
        load(picked)
      end
      handle_keys
      play_next_when_ended
      install_loaded_song
      @feeder.volume = @volume
      draw_frame
    end
    cleanup
  end

  private def init_imgui : Nil
    LibImGui.create_context(nil)
    LibImGui.style_colors_dark(nil)
    io = LibImGui.get_io
    flags_ptr = (io + LibImGui::IMGUI_IO_CONFIG_FLAGS_OFFSET).as(Pointer(Int32))
    flags_ptr.value = flags_ptr.value | LibImGui::ImGuiConfigFlags_DockingEnable
    ini_ptr = (io + LibImGui::IMGUI_IO_INI_FILENAME_OFFSET).as(Pointer(Pointer(UInt8)))
    ini_ptr.value = @ini_path.to_unsafe
    LibImGui.load_ini_settings_from_disk(@ini_path.to_unsafe)
    if File.exists?(FONT_PATH)
      atlas = (io + LibImGui::IMGUI_IO_FONTS_OFFSET).as(Pointer(Pointer(Void))).value
      LibImGui.font_atlas_add_font_from_file(atlas, FONT_PATH, FONT_SIZE, nil, GLYPH_RANGES.to_unsafe.as(Void*))
    end
    LibImGui.impl_glfw_init_for_opengl(@window, true) || abort "ImGui GLFW backend init failed"
    LibImGui.impl_opengl3_init("#version 150".to_unsafe) || abort "ImGui OpenGL3 backend init failed"
    LibGLFW.set_drop_callback(@window, ->(_window : Pointer(Void), count : Int32, paths : UInt8**) {
      if count > 0 && !paths[0].null?
        TunesGui::App.dropped_path = String.new(paths[0])
      end
      nil
    })
    LibGLFW.set_window_refresh_callback(@window, ->(_window : Pointer(Void)) {
      TunesGui::App.redraw_during_resize
      nil
    })
  end

  # Asks for a song to be opened; it is shown when it is ready, and a request made meanwhile replaces this one.
  # *reveal* puts the file list on the file: for a file that did not come from the list (one dropped on the
  # window or given on the command line). A file picked in the list is already shown where it is, and one
  # that follows on its own (the end of a song, Prev, Next) leaves the list where the user has it.
  private def load(path : String, reveal : Bool = false) : Nil
    @loading = File.basename(path)
    @loading_since = Time.instant
    @loader.submit(TunesGui::SongLoader::Request.new(path, @song_number, reveal))
  end

  # Shows the song the loader has finished, if there is one.
  private def install_loaded_song : Nil
    return unless done = @loader.take
    request, result = done
    @loading = nil
    case result
    in String
      @error = result
    in TunesGui::SongLoader::Loaded
      install(request, result)
    end
  end

  private def install(request : TunesGui::SongLoader::Request, loaded : TunesGui::SongLoader::Loaded) : Nil
    player = Tunes::Player.new(loaded.song, SAMPLE_RATE)
    player.looping = @looping
    scopes = TunesGui::Scopes.new(loaded.song)
    @song = loaded.song
    @details = loaded.details
    @player = player
    @roll = loaded.roll
    @scopes = scopes
    @name = File.basename(request.path)
    @path = request.path
    @files.playing_path = request.path
    @files.reveal(request.path) if request.reveal
    @error = nil
    @shown_position = 0.0_f32
    @preview.remember(request.path, loaded.details)
    @feeder.play(player, scopes)
    LibGLFW.set_window_title(@window, "#{@name} - Telly Tunes".to_unsafe)
  end

  # Seconds the audio thread still has to play.
  private def buffered_seconds : Float64
    @audio.available_samples.to_f64 / SAMPLE_RATE
  end

  private def position : Float64
    player = @player
    return 0.0 unless player
    {@feeder.synchronize { player.position_seconds } - buffered_seconds, 0.0}.max
  end

  private def toggle_play : Nil
    player = @player
    return unless player
    if @feeder.playing?
      @feeder.playing = false
    else
      @feeder.synchronize { player.seek(0.0) if player.finished? && buffered_seconds == 0.0 }
      @feeder.playing = true
    end
  end

  private def seek(seconds : Float64) : Nil
    player = @player
    return unless player
    @feeder.synchronize { player.seek(seconds.clamp(0.0, player.song.length_seconds)) }
  end

  private def handle_keys : Nil
    return if LibImGui.is_any_item_active
    toggle_play if LibImGui.is_key_pressed(LibImGui::ImGuiKey_Space, false)
    seek(position - SEEK_STEP) if LibImGui.is_key_pressed(LibImGui::ImGuiKey_LeftArrow, true)
    seek(position + SEEK_STEP) if LibImGui.is_key_pressed(LibImGui::ImGuiKey_RightArrow, true)
  end

  # The feeder thread stops at the end of the music; the next file in the directory then starts, unless a file
  # is being opened already: the one the user asked for wins, and the end of the old song must not replace it.
  private def play_next_when_ended : Nil
    return unless @feeder.take_ended
    return if @loading
    following = @path.try { |current| @files.neighbor(current, 1) }
    load(following) if following
  end

  private def draw_frame : Nil
    return unless TunesGui::GLContext.make_current(@window, "start of the frame", @window_thread)
    Gui::UiScale.update(@window, @settings.text_size)
    LibImGui.impl_opengl3_new_frame
    LibImGui.impl_glfw_new_frame
    LibImGui.new_frame
    draw_window
    LibImGui.render
    return unless TunesGui::GLContext.make_current(@window, "before the first GL call", @window_thread)
    width = 0
    height = 0
    LibGLFW.get_framebuffer_size(@window, pointerof(width), pointerof(height))
    LibGL.viewport(0, 0, width, height)
    LibGL.clear_color(0.0_f32, 0.0_f32, 0.0_f32, 1.0_f32)
    LibGL.clear(LibGL::COLOR_BUFFER_BIT)
    LibImGui.impl_opengl3_render_draw_data(LibImGui.get_draw_data)
    LibGLFW.swap_buffers(@window)
  end

  private def draw_window : Nil
    TunesGui::SongCache.folder = @files.dir
    @preview.begin_frame
    draw_menu_bar
    draw_dockspace
    draw_player_window
    draw_files_window
    draw_details_window
  end

  # Opens the Files window if it is closed, and puts the list on the playing file.
  private def show_playing_in_list : Nil
    return unless path = @path
    @settings.files_open = true
    @files.reveal(path)
  end

  private def draw_menu_bar : Nil
    return unless LibImGui.begin_main_menu_bar
    if LibImGui.begin_menu("View", true)
      @settings.files_open = !@settings.files_open? if LibImGui.menu_item("Files", nil, @settings.files_open?, true)
      show_playing_in_list if LibImGui.menu_item("Show playing file", nil, false, !@path.nil?)
      if LibImGui.menu_item("File preview", nil, @settings.preview_open?, true)
        @settings.preview_open = !@settings.preview_open?
      end
      LibImGui.separator
      @settings.text_size = Gui::UiScale.menu(@settings.text_size)
      if LibImGui.menu_item(DETAILS_TITLE, nil, @settings.details_open?, true)
        @settings.details_open = !@settings.details_open?
      end
      LibImGui.end_menu
    end
    LibImGui.end_main_menu_bar
  end

  # The first run has no saved layout: the file list goes on the left and the player takes the rest.
  private def draw_dockspace : Nil
    viewport = LibImGui.get_main_viewport
    dockspace = LibImGui.get_id("TunesDockSpace".to_unsafe)
    build_default_layout(dockspace, viewport) if LibImGui.dock_builder_get_node(dockspace).null?
    LibImGui.dock_space_over_viewport(dockspace, viewport, 0, Pointer(Void).null)
  end

  private def build_default_layout(dockspace : UInt32, viewport : Void*) : Nil
    size = viewport.as(LibImGui::ImGuiViewport*).value.size
    LibImGui.dock_builder_add_node(dockspace, LibImGui::ImGuiDockNodeFlags_DockSpace)
    LibImGui.dock_builder_set_node_size(dockspace, size)
    files = 0_u32
    player = 0_u32
    LibImGui.dock_builder_split_node(dockspace, LibImGui::ImGuiDir_Left, FILES_SHARE, pointerof(files),
      pointerof(player))
    details = 0_u32
    LibImGui.dock_builder_split_node(player, LibImGui::ImGuiDir_Right, DETAILS_SHARE, pointerof(details),
      pointerof(player))
    LibImGui.dock_builder_dock_window(FILES_TITLE.to_unsafe, files)
    LibImGui.dock_builder_dock_window(PLAYER_TITLE.to_unsafe, player)
    LibImGui.dock_builder_dock_window(DETAILS_TITLE.to_unsafe, details)
    LibImGui.dock_builder_finish(dockspace)
  end

  private def draw_player_window : Nil
    if LibImGui.begin_window(PLAYER_TITLE, nil, 0)
      draw_error
      draw_loading
      draw_transport
      draw_scopes
      draw_roll
    end
    LibImGui.end_window
  end

  # Closing the window (its tab's X) and the View menu entry both change files_open.
  private def draw_files_window : Nil
    return unless @settings.files_open?
    open = true
    if LibImGui.begin_window(FILES_TITLE, pointerof(open), 0)
      preview = @settings.preview_open?
      @files.space_below = preview ? @preview.height_in(LibImGui.get_content_region_avail.y) : 0_f32
      @files.draw
      @preview.draw if preview
    end
    LibImGui.end_window
    @settings.files_open = open
  end

  # Docked beside the player at first, or floating when undocked, with what the file being played says about itself.
  private def draw_details_window : Nil
    return unless @settings.details_open?
    details = @details
    return unless details
    viewport = LibImGui.get_main_viewport.as(LibImGui::ImGuiViewport*).value
    LibImGui.set_next_window_pos(
      LibImGui::ImVec2.new(x: viewport.work_pos.x + viewport.work_size.x - Gui::UiScale.px(DETAILS_WIDTH + 16_f32),
        y: viewport.work_pos.y + Gui::UiScale.px(16_f32)),
      LibImGui::ImGuiCond_FirstUseEver, LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
    LibImGui.set_next_window_size(LibImGui::ImVec2.new(x: Gui::UiScale.px(DETAILS_WIDTH), y: 0_f32),
      LibImGui::ImGuiCond_FirstUseEver)
    open = true
    if LibImGui.begin_window(DETAILS_TITLE, pointerof(open), 0)
      LibImGui.text(@name.to_unsafe, nil)
      LibImGui.separator
      TunesGui::InfoTable.draw("##details", details.items)
    end
    LibImGui.end_window
    @settings.details_open = open
  end

  # A load that takes a moment shows its name and how far it is; a quick one shows nothing.
  private def draw_loading : Nil
    return unless name = @loading
    elapsed = Time.instant - @loading_since
    return if elapsed < LOADING_SHOWN.seconds
    LibImGui.text("Loading #{name}".to_unsafe, nil)
    fraction = @loader.progress
    LibImGui.progress_bar(fraction.to_f32, LibImGui::ImVec2.new(x: -1_f32, y: 0_f32),
      "#{(fraction * 100).to_i} %   #{elapsed.total_seconds.to_i} s".to_unsafe)
    LibImGui.separator
  end

  private def draw_error : Nil
    message = @error
    return unless message
    LibImGui.push_style_color(LibImGui::ImGuiCol_Text, ERROR_COLOR)
    LibImGui.push_text_wrap_pos(0_f32)
    LibImGui.text(message.to_unsafe, nil)
    LibImGui.pop_text_wrap_pos
    LibImGui.pop_style_color(1)
    LibImGui.separator
  end

  private def draw_transport : Nil
    player = @player
    song = @song
    unless player && song
      LibImGui.text("Drop a music file on the window, or start with: telly-tunes FILE".to_unsafe, nil)
      return
    end
    LibImGui.text(@name.to_unsafe, nil)
    no_size = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
    draw_step_button("Prev", -1, no_size)
    LibImGui.same_line(0_f32, -1_f32)
    label = @feeder.playing? ? "Pause" : "Play"
    toggle_play if LibImGui.button("#{label}##play".to_unsafe, no_size)
    LibImGui.same_line(0_f32, -1_f32)
    draw_step_button("Next", 1, no_size)
    LibImGui.same_line(0_f32, -1_f32)
    if LibImGui.button("Restart".to_unsafe, no_size)
      @feeder.synchronize { player.seek(0.0) }
      @feeder.playing = true
    end
    LibImGui.same_line(0_f32, -1_f32)
    if LibImGui.checkbox("Loop".to_unsafe, pointerof(@looping))
      @feeder.synchronize { player.looping = @looping }
    end
    LibImGui.same_line(0_f32, -1_f32)
    LibImGui.set_next_item_width(Gui::UiScale.px(160_f32))
    LibImGui.slider_int("Volume".to_unsafe, pointerof(@volume), 0, 100, "%d%%".to_unsafe, 0)
    draw_seek_bar(player, song)
  end

  # Plays the file before or after the current one in its directory; greyed out when there is none.
  private def draw_step_button(label : String, step : Int32, size : LibImGui::ImVec2) : Nil
    target = @path.try { |current| @files.neighbor(current, step) }
    LibImGui.begin_disabled(target.nil?)
    load(target) if LibImGui.button("#{label}##step#{step}".to_unsafe, size) && target
    LibImGui.end_disabled
  end

  private def draw_seek_bar(player : Tunes::Player, song : Tunes::Song) : Nil
    @shown_position = position.to_f32
    LibImGui.set_next_item_width(-1_f32)
    if LibImGui.slider_float("##seek".to_unsafe, pointerof(@shown_position), 0_f32, song.length_seconds.to_f32,
         "%.1f s".to_unsafe, 0)
      seek(@shown_position.to_f64)
    end
    LibImGui.text("Length #{clock(song.length_seconds)}".to_unsafe, nil)
    LibImGui.separator
  end

  private def clock(seconds : Float64) : String
    total = seconds.round.to_i
    "#{total // 60}:#{(total % 60).to_s.rjust(2, '0')}"
  end

  private def draw_scopes : Nil
    player = @player
    scopes = @scopes
    return unless player && scopes
    @feeder.synchronize { scopes.draw(player, @audio.available_samples, LibImGui.get_content_region_avail.x) }
    LibImGui.separator
  end

  private def draw_roll : Nil
    song = @song
    roll = @roll
    return unless song && roll
    roll.draw((position * song.chip_clock_hz).to_i64, LibImGui.get_content_region_avail)
  end

  # GLFW changes the working directory of a macOS bundle to its Resources folder, which is no place to
  # start browsing music.
  private def default_start_dir : String
    {% if flag?(:mac_bundle) %}
      Path.home.to_s
    {% else %}
      Dir.current
    {% end %}
  end

  # Puts the window where it was last closed, on the same monitor if that is still connected.
  private def restore_window_geometry : Nil
    monitor = Gui::Monitors.for_key(@settings.last_monitor)
    area_x, area_y, area_w, area_h = Gui::Monitors.work_area(monitor)
    area = TunesGui::WindowGeometry::Rect.new(area_x, area_y, area_w, area_h)
    saved = @settings.monitors[Gui::Monitors.key(monitor)]?
    fitted = TunesGui::WindowGeometry.fit(saved, area, INITIAL_W, INITIAL_H)
    LibGLFW.set_window_pos(@window, fitted.x, fitted.y)
    LibGLFW.set_window_size(@window, fitted.w, fitted.h)
  end

  private def remember_window_geometry : Nil
    x = 0
    y = 0
    w = 0
    h = 0
    LibGLFW.get_window_pos(@window, pointerof(x), pointerof(y))
    LibGLFW.get_window_size(@window, pointerof(w), pointerof(h))
    key = Gui::Monitors.key(Gui::Monitors.for_window(@window))
    @settings.last_monitor = key
    @settings.monitors[key] = TunesGui::WindowGeometry::Rect.new(x, y, w, h)
  end

  private def cleanup : Nil
    @settings.dir = @files.dir
    remember_window_geometry
    @settings.save
    LibImGui.impl_opengl3_shutdown
    LibImGui.impl_glfw_shutdown
    LibImGui.destroy_context(nil)
    @feeder.stop
    @loader.stop
    @preview.stop
    @audio.cleanup
    LibGLFW.destroy_window(@window)
    LibGLFW.terminate
  end
end
