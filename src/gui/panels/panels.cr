# ImGui panels for the ZX Spectrum emulator.
#
# Each panel is a dockable ImGui window. Status-bar icons toggle the
# Settings, Keyboard, and Tape windows; the Display window
# is always shown. The user composes the layout by docking, splitting,
# and tearing tabs; ImGui persists the layout in its ini file.
#
# The Gui::ImGuiPanels class is split across multiple files under panels/,
# each re-opening the class with the draw_* methods for one logical window.
# Instance variables and shared boilerplate live here.

require "../bindings/imgui"
require "../core/machine_image"
require "../core/fuzzy_match"

require "./menu_bar"
require "./status_bar"
require "./display_panel"
require "./settings_panel"
require "./machine_panel"
require "./storage_panel"
require "./speed_panel"
require "./joystick_panel"
require "./recording_panel"
require "./browser_panel"
require "./help_panel"
require "./mismatch_panel"
require "./about_panel"

class Gui::ImGuiPanels
  property volume : Int32 = 100
  @machine_index : Int32 = 0

  # Half-mode border thickness around the 256x192 paper. 16+256+16 = 288
  # and 12+192+12 = 216, so 288:216 = 4:3 - the image is 4:3 in
  # square-pixel space, regardless of the per-machine composite size.
  HALF_BORDER_X = 16
  HALF_BORDER_Y = 12
  HALF_W        = Gui::App::INNER_W + 2 * HALF_BORDER_X # 288
  HALF_H        = Gui::App::INNER_H + 2 * HALF_BORDER_Y # 216

  property? turbo : Bool = false
  property? paused : Bool = false
  property border_mode : Config::BorderMode = Config::BorderMode::Full
  # How composite frames are combined before display. Read by App's
  # display path. See Config::GigascreenMode for the rationale.
  property gigascreen_mode : Config::GigascreenMode = Config::GigascreenMode::Off

  # When on, the App loop flips Turbo on as soon as the tape starts playing and back off when it
  # stops. It simply uncaps CPU pacing for the duration of the load; orthogonal to `tape_traps?`,
  # which short-circuits ROM `LD-BYTES` entirely.
  property? auto_fast_load : Bool = false

  # When on, the emulator intercepts the 48K ROM `LD-BYTES` routine and loads standard-speed blocks
  # instantly. Defaults on for new sessions; persisted.
  property? tape_traps : Bool = true

  # When on, loading a snapshot whose machine differs from the running emulator silently switches
  # machines instead of opening the confirm popup. Off by default so first-time users see the
  # explanation; flipped on by the Settings panel and persisted.
  property? auto_switch_machine : Bool = false

  # Auto-start triggers for background recording (persisted). App fires Start
  # on these events; recording is otherwise manual via the transport buttons.
  property? record_on_start : Bool = true
  property? record_on_reset : Bool = true
  property? record_on_tape_end : Bool = false

  # Manual recording transport request set by the Recording window's buttons
  # (:start / :stop / :restart). App consumes it each frame and drives the
  # emulator. nil when no button was pressed.
  @recording_action_request : Symbol? = nil

  def request_recording_action(action : Symbol) : Nil
    @recording_action_request = action
  end

  def consume_recording_action : Symbol?
    action = @recording_action_request
    @recording_action_request = nil
    action
  end

  # GLFW keycode held to rewind live play. Default 96 = grave accent (`). Persisted.
  property rewind_key : Int32 = 96

  # Transient: while true the recording panel is waiting for the user to press a key to bind as the
  # rewind key. App scans for the next key press, sets rewind_key, and clears this. Not persisted.
  property? rewind_key_capturing : Bool = false

  # Measured emulation speed: written by App once per second from achieved fps / 50. Read-only as
  # far as the panels are concerned. The Speed panel surfaces this as the "Actual" readout.
  property speed_multiplier : Float32 = 1.0_f32

  # Target emulation speed as a percentage (100.0 = real-time). Written by the Speed panel's slider
  # / preset buttons; read by App to scale the wall-clock frame period. Range matches the slider:
  # 10-1000% (log-scaled, 100% at midpoint). Above 1000% the user uses Turbo, which bypasses
  # pacing entirely. Snapped to whole-percent so WSOLA's output-rate accounting can stay in pure
  # integer math.
  getter target_speed_pct : Float32 = 100.0_f32

  def target_speed_pct=(v : Float32)
    @target_speed_pct = v.round
  end

  # Audio reconciliation strategy for non-100% speeds.
  property audio_speed_mode : Spectrum::Audio::SpeedMode = Spectrum::Audio::SpeedMode::DropFrames

  # Per-window visibility flags.
  @settings_window_open : Bool = false
  @machine_window_open : Bool = false
  @storage_window_open : Bool = false
  @storage_tab_request : Symbol? = nil
  @speed_window_open : Bool = false
  @joystick_window_open : Bool = false

  # Full-display-window mode state.
  @full_display : Bool = false
  @saved_panel_state : NamedTuple(settings: Bool, machine: Bool,
    storage: Bool, speed: Bool,
    joystick: Bool,
    recording: Bool,
    help: Bool,
    about: Bool)? = nil

  # Joystick settings.
  property? joystick_kempston : Bool = true
  property? joystick_sinclair1 : Bool = false
  property? joystick_sinclair2 : Bool = false
  property? joystick_cursor : Bool = false
  property joystick_gamepad_index : Int32 = -1
  property joystick_deadzone : Float32 = 0.15_f32
  property? joystick_keyboard_fallback : Bool = true

  # File browser state.
  getter? browser_open : Bool = false
  @browser_mode : Symbol = :load # :load | :save
  # What a :save browser is saving. :state uses the format combo (szx/z80/sna);
  # :recording forces a fixed .rzx extension and routes to the recording
  # request channel instead of the state one.
  @browser_save_kind : Symbol = :state # :state | :recording
  property browser_dir : String = Dir.current
  @browser_load_request : String? = nil
  @browser_save_request : String? = nil
  @browser_save_filename_buf : Bytes = Bytes.new(256)
  @browser_overwrite_pending : Bool = false

  # Index of the highlighted entry in the file list (into the nav-entry list
  # built each frame: parent "..", then dirs, then files). Single-click /
  # arrow keys move the selection; double-click / Enter activates it. A
  # request is set so the list scrolls to keep a keyboard selection visible.
  @browser_selected_index : Int32 = 0
  @browser_scroll_to_selected : Bool = false

  # Fuzzy-search box (load mode). The list is filtered + ranked while the box
  # is non-empty. @browser_focus_search asks the next frame to focus the box
  # (set when the browser opens); @browser_last_query detects query changes so
  # the selection can snap back to the top result.
  @browser_search_buf : Bytes = Bytes.new(256)
  @browser_focus_search : Bool = false
  @browser_last_query : String = ""

  # Anchor for the floating thumbnail-strip preview: the screen-space rect of
  # the selected file row, captured during list rendering and consumed after
  # the browser window closes to position the preview beside (and above/below) it.
  @browser_preview_path : String? = nil
  @browser_sel_anchor_valid : Bool = false
  @browser_sel_right : Float32 = 0_f32
  @browser_sel_top : Float32 = 0_f32
  @browser_sel_bottom : Float32 = 0_f32

  # Drives whether the preview sits above or below the row: when the selection
  # moves down the list we place it above (so it doesn't cover the next row the
  # user is heading toward), and below when the selection moves up.
  @browser_prev_selected_index : Int32 = 0
  @browser_preview_above : Bool = false

  # Tape SCREEN$ thumbnail cache. Keyed by (file_path, screen_index).
  # Entries are GL texture IDs; cleared on directory change so stale
  # textures don't accumulate. A nil entry means "parsed, no screens".
  @browser_thumb_cache : Hash({String, Int32}, UInt32?) = Hash({String, Int32}, UInt32?).new
  @browser_thumb_cache_dir : String = ""

  # Save-as format selection.
  @save_format_index : Int32 = 0

  property recent_files : Array(String) = [] of String

  # Machine-mismatch popup state.
  @mismatch_path : String? = nil
  @mismatch_target : String = ""
  @mismatch_popup_request : Bool = false

  # About window visibility (toggled from the Help menu).
  @about_window_open : Bool = false

  @quit_requested : Bool = false
  @recording_window_open : Bool = false

  # Set to a full path when the user confirms a "Save Recording" destination
  # in the browser (save-kind :recording). Consumed by App, which writes the
  # active RZX recording there.
  @recording_save_request : String? = nil

  # Transient HUD message.
  @status_flash : {String, Time::Instant}? = nil
  STATUS_FLASH_DURATION = Time::Span.new(seconds: 0, nanoseconds: 1_500_000_000)

  def flash_status(message : String) : Nil
    @status_flash = {message, Time.instant}
  end

  @help_window_open : Bool = false
  @tape_show_metadata : Bool = true
  @tape_follow_current : Bool = true
  @tape_last_followed_current : Int32 = -1
  @tape_prev_scroll_y : Float32 = 0.0_f32
  @tape_pending_scroll : Bool = false
  @fit_focused_pending : Bool = false
  @restoring_layout : Bool = true
  @machine_switch_request : String? = nil

  # --- Public API methods ---

  def toggle_turbo : Nil
    @turbo = !@turbo
  end

  private def leave_pause_and_turbo : Nil
    @paused = false
    @turbo = false
  end

  def toggle_pause(emu : Api::TellyPeppr? = nil) : Nil
    return if @paused && emu && emu.rzx_at_end?
    @paused = !@paused
  end

  def show_storage_window(tab : Symbol = :tape) : Nil
    @storage_window_open = true
    @storage_tab_request = tab
  end

  def full_display? : Bool
    @full_display
  end

  def toggle_full_display : Nil
    if @full_display
      exit_full_display
    else
      enter_full_display
    end
  end

  private def enter_full_display : Nil
    @saved_panel_state = {
      settings:  @settings_window_open,
      machine:   @machine_window_open,
      storage:   @storage_window_open,
      speed:     @speed_window_open,
      joystick:  @joystick_window_open,
      recording: @recording_window_open,
      help:      @help_window_open,
      about:     @about_window_open,
    }
    @settings_window_open = false
    @machine_window_open = false
    @storage_window_open = false
    @speed_window_open = false
    @joystick_window_open = false
    @recording_window_open = false
    @help_window_open = false
    @about_window_open = false
    @full_display = true
  end

  private def exit_full_display : Nil
    if s = @saved_panel_state
      @settings_window_open = s[:settings]
      @machine_window_open = s[:machine]
      @storage_window_open = s[:storage]
      @speed_window_open = s[:speed]
      @joystick_window_open = s[:joystick]
      @recording_window_open = s[:recording]
      @help_window_open = s[:help]
      @about_window_open = s[:about]
    end
    @saved_panel_state = nil
    @full_display = false
  end

  # Writes panel-visibility flags as Key=Value lines.
  # ameba:disable Metrics/CyclomaticComplexity
  def write_panel_state(io : IO) : Nil
    io << "Settings=" << (@settings_window_open ? '1' : '0') << '\n'
    io << "Machine=" << (@machine_window_open ? '1' : '0') << '\n'
    io << "Storage=" << (@storage_window_open ? '1' : '0') << '\n'
    io << "Speed=" << (@speed_window_open ? '1' : '0') << '\n'
    io << "Joystick=" << (@joystick_window_open ? '1' : '0') << '\n'
    io << "Recording=" << (@recording_window_open ? '1' : '0') << '\n'
    io << "About=" << (@about_window_open ? '1' : '0') << '\n'
    io << "JoyKempston=" << (@joystick_kempston ? '1' : '0') << '\n'
    io << "JoySinclair1=" << (@joystick_sinclair1 ? '1' : '0') << '\n'
    io << "JoySinclair2=" << (@joystick_sinclair2 ? '1' : '0') << '\n'
    io << "JoyCursor=" << (@joystick_cursor ? '1' : '0') << '\n'
    io << "JoyGamepadIndex=" << @joystick_gamepad_index << '\n'
    io << "JoyDeadzone=" << @joystick_deadzone << '\n'
    io << "JoyKbdFallback=" << (@joystick_keyboard_fallback ? '1' : '0') << '\n'
    io << "TapeShowMetadata=" << (@tape_show_metadata ? '1' : '0') << '\n'
    io << "TapeFollowCurrent=" << (@tape_follow_current ? '1' : '0') << '\n'
    io << "AutoFastLoad=" << (@auto_fast_load ? '1' : '0') << '\n'
    io << "TapeTraps=" << (@tape_traps ? '1' : '0') << '\n'
  end

  # Restores one Key=Value line from write_panel_state.
  # ameba:disable Metrics/CyclomaticComplexity
  def restore_panel_state(key : String, value : String) : Nil
    bool = value == "1"
    case key
    when "Settings"          then @settings_window_open = bool
    when "Machine"           then @machine_window_open = bool
    when "Storage"           then @storage_window_open = bool
    when "Speed"             then @speed_window_open = bool
    when "Joystick"          then @joystick_window_open = bool
    when "Recording"         then @recording_window_open = bool
    when "About"             then @about_window_open = bool
    when "JoyKempston"       then @joystick_kempston = bool
    when "JoySinclair1"      then @joystick_sinclair1 = bool
    when "JoySinclair2"      then @joystick_sinclair2 = bool
    when "JoyCursor"         then @joystick_cursor = bool
    when "JoyGamepadIndex"   then @joystick_gamepad_index = value.to_i? || -1
    when "JoyDeadzone"       then @joystick_deadzone = (value.to_f32? || 0.15_f32)
    when "JoyKbdFallback"    then @joystick_keyboard_fallback = bool
    when "TapeShowMetadata"  then @tape_show_metadata = bool
    when "TapeFollowCurrent" then @tape_follow_current = bool
    when "AutoFastLoad"      then @auto_fast_load = bool
    when "TapeTraps"         then @tape_traps = bool
    end
  end

  # --- Shared helpers ---

  # F4 -> request the focused window to fit its content on the next frame.
  def request_fit_focused : Nil
    @fit_focused_pending = true
  end

  def clear_fit_focused_pending : Nil
    @fit_focused_pending = false
  end

  def mark_layout_restored : Nil
    @restoring_layout = false
  end

  private def panel_appearing_flags : Int32
    @restoring_layout ? LibImGui::ImGuiWindowFlags_NoFocusOnAppearing : 0
  end

  private def fit_if_focused(width : Float32, height : Float32) : Nil
    return unless @fit_focused_pending
    return unless LibImGui.is_window_focused(0)
    LibImGui.set_window_size(
      LibImGui::ImVec2.new(x: width, y: height),
      LibImGui::ImGuiCond_Always,
    )
  end

  private def draw_fit_context_menu : Nil
    return if LibImGui.is_window_docked
    if LibImGui.begin_popup_context_item(nil,
         LibImGui::ImGuiPopupFlags_MouseButtonRight)
      if LibImGui.menu_item(Gui::Strings::Menus::FIT_TO_CONTENT, "F4", false, true)
        request_fit_focused
      end
      LibImGui.end_popup
    end
  end

  def consume_machine_switch_request : String?
    req = @machine_switch_request
    @machine_switch_request = nil
    req
  end

  def consume_browser_load_request : String?
    req = @browser_load_request
    @browser_load_request = nil
    req
  end

  def consume_browser_save_request : String?
    req = @browser_save_request
    @browser_save_request = nil
    req
  end

  def consume_recording_save_request : String?
    req = @recording_save_request
    @recording_save_request = nil
    req
  end

  def consume_quit_request : Bool
    q = @quit_requested
    @quit_requested = false
    q
  end

  # --- Save format ---

  def save_format : Symbol
    SAVE_FORMATS[@save_format_index][0]
  end

  def save_format=(sym : Symbol) : Nil
    idx = SAVE_FORMATS.index { |(s, _, _)| s == sym }
    @save_format_index = idx if idx
  end

  SAVE_FORMATS = [
    {:szx, ".szx", Gui::Strings::Browser::SAVE_FORMAT_SZX},
    {:z80, ".z80", Gui::Strings::Browser::SAVE_FORMAT_Z80},
    {:sna, ".sna", Gui::Strings::Browser::SAVE_FORMAT_SNA},
  ]

  def open_machine_mismatch_popup(path : String, target_machine : String) : Nil
    @mismatch_path = path
    @mismatch_target = target_machine
    @mismatch_popup_request = true
  end

  def queue_machine_switch_and_load(machine : String, path : String) : Nil
    @machine_switch_request = machine
    @browser_load_request = path
  end

  def open_save_browser(default_filename : String) : Nil
    @browser_mode = :save
    @browser_save_kind = :state
    set_browser_filename(default_filename)
    @browser_overwrite_pending = false
    @browser_selected_index = 0
    @browser_open = true
  end

  # Open the browser to save the active recording. Same widget as state
  # saves, but fixed to `.rzx` and routed to the recording request.
  def open_save_recording_browser(default_filename : String) : Nil
    @browser_mode = :save
    @browser_save_kind = :recording
    set_browser_filename(default_filename)
    @browser_overwrite_pending = false
    @browser_selected_index = 0
    @browser_open = true
  end

  def toggle_help_window : Nil
    @help_window_open = !@help_window_open
  end

  def open_load_browser : Nil
    @browser_mode = :load
    @browser_selected_index = 0
    clear_browser_search
    @browser_focus_search = true
    @browser_open = true
  end

  # Empties the fuzzy-search box and its change-tracking state.
  private def clear_browser_search : Nil
    @browser_search_buf.to_unsafe.clear(@browser_search_buf.size)
    @browser_last_query = ""
  end

  # Current search query (text up to the buffer's NUL terminator).
  private def browser_search_query : String
    String.new(@browser_search_buf.to_unsafe)
  end

  # --- Browser thumbnail cache ---

  THUMBNAIL_TEX_W = 256_u32
  THUMBNAIL_TEX_H = 192_u32

  # Clears all cached thumbnail textures. Called when the browser closes or
  # the directory changes so stale GL resources don't accumulate.
  private def clear_browser_thumb_cache : Nil
    @browser_thumb_cache.each_value do |tex_id|
      if tex_id
        id = tex_id
        LibGL.delete_textures(1, pointerof(id))
      end
    end
    @browser_thumb_cache.clear
    @browser_thumb_cache_dir = ""
  end

  # Returns cached GL texture IDs (one per screen), or nil when the file has
  # no previewable screen or isn't a previewable format. Results are cached by
  # (path, index); on first call for a file, extracts + renders + uploads.
  # A return value of nil means "parsed, nothing to show" - the negative
  # result is cached so we don't re-parse on every hover.
  private def browser_thumbnails_for(path : String) : Array(UInt32)?
    return nil unless browser_previewable?(path)
    return cached_browser_thumbnails(path) if @browser_thumb_cache.has_key?({path, 0})
    build_browser_thumbnails(path)
  end

  # Formats we can render a SCREEN$ preview for: tapes (one per SCREEN$ block)
  # and SZX/Z80 snapshots (the on-screen page).
  private def browser_previewable?(path : String) : Bool
    ext = File.extname(path).downcase
    ext == ".tap" || ext == ".tzx" || ext == ".szx" || ext == ".z80"
  end

  # Reassembles a previously-cached thumbnail set: the consecutive non-nil
  # texture IDs at (path, 0), (path, 1), ... A nil at index 0 (negative cache)
  # yields nil.
  private def cached_browser_thumbnails(path : String) : Array(UInt32)?
    result = [] of UInt32
    index = 0
    while tex = @browser_thumb_cache[{path, index}]?
      result << tex
      index += 1
    end
    result.empty? ? nil : result
  end

  # Extracts, uploads, and caches the preview thumbnails for a file. A
  # malformed or truncated file must not crash the emulator - any parse
  # failure is treated as "no preview" and cached so we don't retry it.
  private def build_browser_thumbnails(path : String) : Array(UInt32)?
    rgbs = browser_preview_rgb(path)
    if rgbs.empty?
      @browser_thumb_cache[{path, 0}] = nil
      return nil
    end

    result = [] of UInt32
    rgbs.each_with_index do |rgb, i|
      tex_id = upload_thumbnail_texture(rgb)
      @browser_thumb_cache[{path, i}] = tex_id
      result << tex_id
    end
    result
  end

  # 256x192x3 RGB24 preview buffers for a file: one per SCREEN$ block for a
  # tape, the single on-screen page for an SZX/Z80 snapshot. Empty for anything
  # else or on any parse failure.
  private def browser_preview_rgb(path : String) : Array(Bytes)
    case File.extname(path).downcase
    when ".tap", ".tzx"
      Spectrum::Tape::Thumbnail.extract_screens(path)
        .compact_map { |raw| Spectrum::ULA::ScreenRenderer.render(raw) }
    when ".szx", ".z80"
      rgb = Spectrum::Snapshot::Thumbnail.extract_screen(path)
      rgb ? [rgb] : [] of Bytes
    else
      [] of Bytes
    end
  rescue
    [] of Bytes
  end

  # Uploads a 256×192 RGB24 buffer as a GL texture with nearest-neighbour
  # filtering. Returns the texture ID.
  private def upload_thumbnail_texture(rgb24 : Bytes) : UInt32
    tex = 0_u32
    LibGL.gen_textures(1, pointerof(tex))
    LibGL.bind_texture(LibGL::TEXTURE_2D, tex)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MIN_FILTER, LibGL::NEAREST)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_MAG_FILTER, LibGL::NEAREST)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_S, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_parameteri(LibGL::TEXTURE_2D, LibGL::TEXTURE_WRAP_T, LibGL::CLAMP_TO_EDGE)
    LibGL.tex_image_2d(LibGL::TEXTURE_2D, 0, LibGL::RGB8,
      THUMBNAIL_TEX_W.to_i32, THUMBNAIL_TEX_H.to_i32, 0,
      LibGL::RGB, LibGL::UNSIGNED_BYTE, rgb24.to_unsafe.as(Void*))
    tex
  end

  private def set_browser_filename(name : String) : Nil
    @browser_save_filename_buf.to_unsafe.clear(@browser_save_filename_buf.size)
    bytes = name.to_slice
    n = Math.min(bytes.size, @browser_save_filename_buf.size - 1)
    bytes[0, n].copy_to(@browser_save_filename_buf.to_unsafe, n)
  end

  private def browser_filename : String
    String.new(@browser_save_filename_buf.to_unsafe)
  end

  # --- Save state request/consume ---

  @save_state_request : Bool = false

  def consume_save_state_request : Bool
    s = @save_state_request
    @save_state_request = false
    s
  end

  # --- Status-bar toggle helpers ---

  private def toggle_settings_window : Nil
    @settings_window_open = !@settings_window_open
  end

  private def toggle_machine_window : Nil
    @machine_window_open = !@machine_window_open
  end

  private def toggle_storage_window : Nil
    @storage_window_open = !@storage_window_open
  end

  private def toggle_speed_window : Nil
    @speed_window_open = !@speed_window_open
  end

  private def toggle_joystick_window : Nil
    @joystick_window_open = !@joystick_window_open
  end

  private def toggle_recording_window : Nil
    @recording_window_open = !@recording_window_open
  end

  # --- Text helpers ---

  private def ig_text(str : String) : Nil
    LibImGui.text(str.to_unsafe, nil)
  end

  private def ig_text_multiline(str : String) : Nil
    str.each_line(chomp: true) { |line| ig_text(line) }
  end

  # Draws text that wraps at `em` character-widths from the current left edge -
  # useful in auto-sizing tooltips/popups, which otherwise grow to one long line.
  private def ig_text_wrapped(str : String, em : Float32 = 24_f32) : Nil
    LibImGui.push_text_wrap_pos(LibImGui.get_cursor_pos_x + LibImGui.get_font_size * em)
    ig_text(str)
    LibImGui.pop_text_wrap_pos
  end

  private def draw_color_swatch(color : UInt32) : Nil
    size = LibImGui.get_text_line_height
    origin = LibImGui.get_cursor_screen_pos
    draw_list = LibImGui.get_window_draw_list
    LibImGui.draw_list_add_rect_filled(draw_list,
      LibImGui::ImVec2.new(x: origin.x, y: origin.y),
      LibImGui::ImVec2.new(x: origin.x + size, y: origin.y + size),
      color, 0_f32, 0)
    LibImGui.dummy(LibImGui::ImVec2.new(x: size, y: size))
  end

  # Returns true when the joystick keyboard fallback is actively engaged
  # (some ZX type on, fallback on, no gamepad detected).
  private def joystick_keyboard_fallback_engaged? : Bool
    return false unless joystick_keyboard_fallback?
    return false unless joystick_kempston? || joystick_sinclair1? ||
                        joystick_sinclair2? || joystick_cursor?
    (LibGLFW::JOYSTICK_1..LibGLFW::JOYSTICK_16).none? do |jid|
      LibGLFW.joystick_present(jid) != 0 && LibGLFW.joystick_is_gamepad(jid) != 0
    end
  end

  # --- Panel defaults ---

  PANEL_DEFAULT_X      =  60_f32
  PANEL_DEFAULT_Y      =  80_f32
  PANEL_DEFAULT_W      = 380_f32
  PANEL_DEFAULT_H      = 460_f32
  PANEL_DEFAULT_OFFSET =  24_f32

  @next_panel_offset_idx : Int32 = 0

  private def place_panel_window_default(_dockspace_id : UInt32) : Nil
    idx = @next_panel_offset_idx
    @next_panel_offset_idx = (idx + 1) % 4
    pos = LibImGui::ImVec2.new(
      x: PANEL_DEFAULT_X + idx * PANEL_DEFAULT_OFFSET,
      y: PANEL_DEFAULT_Y + idx * PANEL_DEFAULT_OFFSET)
    size = LibImGui::ImVec2.new(x: PANEL_DEFAULT_W, y: PANEL_DEFAULT_H)
    LibImGui.set_next_window_pos(pos, LibImGui::ImGuiCond_FirstUseEver,
      LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
    LibImGui.set_next_window_size(size, LibImGui::ImGuiCond_FirstUseEver)
  end

  # --- Shared color constants ---

  REC_DOT_COLOR         = LibImGui::ImVec4.new(x: 0.90_f32, y: 0.25_f32, z: 0.25_f32, w: 1_f32)
  STATUS_ON             = LibImGui::ImVec4.new(x: 0.40_f32, y: 0.85_f32, z: 0.40_f32, w: 1_f32)
  STATUS_OFF            = LibImGui::ImVec4.new(x: 0.45_f32, y: 0.45_f32, z: 0.45_f32, w: 1_f32)
  HINT_TEXT_GRAY        = LibImGui::ImVec4.new(x: 0.60_f32, y: 0.60_f32, z: 0.60_f32, w: 1_f32)
  TAPE_TURBO_COLOR      = LibImGui::ImVec4.new(x: 0.95_f32, y: 0.45_f32, z: 0.45_f32, w: 1_f32)
  TAPE_TIMING_COLOR     = LibImGui::ImVec4.new(x: 0.55_f32, y: 0.80_f32, z: 0.95_f32, w: 1_f32)
  TAPE_FLOW_COLOR       = LibImGui::ImVec4.new(x: 0.95_f32, y: 0.75_f32, z: 0.35_f32, w: 1_f32)
  TAPE_META_COLOR       = LibImGui::ImVec4.new(x: 0.60_f32, y: 0.60_f32, z: 0.60_f32, w: 1_f32)
  TAPE_DETAIL_DIM_COLOR = LibImGui::ImVec4.new(x: 0.55_f32, y: 0.55_f32, z: 0.55_f32, w: 1_f32)
  TAPE_LOADER_COLOR     = LibImGui::ImVec4.new(x: 0.70_f32, y: 0.60_f32, z: 0.95_f32, w: 1_f32)

  # --- Browser extensions ---

  BROWSER_EXTS = [".tap", ".tzx", ".z80", ".sna", ".szx", ".rzx", ".dsk", ".trd", ".scl"]

  TRANSPORT_ICON_FONT_SIZE = 24_f32
end
