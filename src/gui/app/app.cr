# GLFW + miniaudio + OpenGL GUI application for the ZX Spectrum emulator.
#
# The GLFW window is just a host for an ImGui dockspace. Layout is owned
# by ImGui (docking branch): the user composes Display, Settings,
# Debugger, Keyboard, and Tape windows by docking, splitting, and
# tearing tabs. ImGui persists the layout in its ini file. The status
# bar is a fixed bottom strip via BeginViewportSideBar; everything
# above is the dockspace.
#
# Emulation is paced by the machine's CPU clock - 48K at 50.080 Hz,
# 128K at 50.019 Hz. Audio drift between the emulator's clock and
# miniaudio's 44.1 kHz crystal is corrected by a slow P controller
# that nudges the effective sample rate, capped well below audible.

require "../bindings/glfw"
require "../bindings/gl"
require "../bindings/mac_open"
require "../core/renderer"
require "../core/audio"
require "../core/audio_pipeline"
require "../core/strings"
require "../core/ui_scale"
require "../core/keyboard_map"
require "../panels/panels"
require "../imgui_settings_handler"
require "../../api"
require "../../config/settings"
require "../../config/paths"
require "../../version"

# Sub-files that extend the same class (each re-opens class Gui::App).
require "./frame_pacer"
require "./audio_control"
require "./input"
require "./save_state"
require "./load_path"
require "./machine_switch"
require "./display"
require "./config_persist"
require "./script_runner"
require "./tape_turbo"
require "./rendering"

class Gui::App
  INNER_W = Spectrum::ULA::ULA48K::SCREEN_WIDTH  # 256
  INNER_H = Spectrum::ULA::ULA48K::SCREEN_HEIGHT # 192

  # Maximum composite framebuffer size across all supported machines.
  # Pentagon's 352x304 sits at the high-water mark.
  MAX_COMPOSITE_W = 352
  MAX_COMPOSITE_H = 304

  STATUS_BAR_PX_H = 40

  INITIAL_PX_W = 1100
  INITIAL_PX_H =  800

  SAMPLE_RATE           = 44100
  MAX_SAMPLES_PER_FRAME = (70908.0 * SAMPLE_RATE / 3_500_000).ceil.to_i + 1
  TARGET_QUEUED_AUDIO   = (MAX_SAMPLES_PER_FRAME * sizeof(Float32) * 3)

  CATCH_UP_LIMIT_FRAMES = 5

  AUDIO_CORRECTION_INTERVAL_MS = 250_u32
  AUDIO_CORRECTION_GAIN        =     0.1
  AUDIO_CORRECTION_MAX_HZ      =      50
  AUDIO_QUEUE_SETPOINT_SAMPLES = MAX_SAMPLES_PER_FRAME * 2

  # Wall-clock minimum between renders. At target speeds > 100% the emulated frame period drops
  # below this, so without a wall-clock gate we'd burn the host CPU re-rendering identical-looking
  # ImGui frames (and, with swap_interval(1), block on vsync) for every emulated frame. ~60 Hz keeps
  # the UI smooth while leaving the bulk of the host budget for emulation.
  RENDER_WALL_INTERVAL = Time::Span.new(nanoseconds: 16_666_667_i64)

  # GUI tick deadline used while turbo (or any burst-mode caller) is active.
  # Pegs one outer loop iteration to ~60 Hz wall so GLFW input polling and
  # ImGui new-frame happen at a UI-natural cadence; the emulator absorbs the
  # speed-up inside an inner burst that runs until the deadline (`@next_gui_at`).
  # The render follows the burst, so the emulator gets all the time that
  # rendering does not use.
  TURBO_GUI_PERIOD = Time::Span.new(nanoseconds: 16_666_667_i64)

  # Above this ring-buffer fill, skip the per-frame audio mix entirely - the device already has
  # plenty queued, and `ula.generate_audio` is the most expensive thing in the non-emulation path.
  # Set just above the drift-corrector setpoint so the corrector still has room to track around it.
  AUDIO_SKIP_FILL_SAMPLES = AUDIO_QUEUE_SETPOINT_SAMPLES + MAX_SAMPLES_PER_FRAME

  SPEED_SAMPLE_WINDOW = Time::Span.new(seconds: 1)

  # Frames of forward-mixed PCM retained for reversed rewind audio. ~60 s at
  # 50 Hz (~16 MB at 44.1 kHz mono). Rewinding past this plays silent.
  REWIND_AUDIO_MAX_FRAMES = 3000

  # Hotkeys we handle. Polled per frame with edge detection so holding the key doesn't
  # repeat-toggle. Esc is dispatched only while full-display-window mode is active (see
  # poll_hotkeys) - outside that mode it's left to ImGui's modal-dismiss convention.
  HOTKEYS = {
    LibGLFW::KEY_F1, LibGLFW::KEY_F2, LibGLFW::KEY_F4, LibGLFW::KEY_F5,
    LibGLFW::KEY_F6, LibGLFW::KEY_F7, LibGLFW::KEY_F11,
    LibGLFW::KEY_ESCAPE,
  }

  FONT_PATH = File.join(Config::Paths.fonts_dir, "UI.ttf")
  FONT_SIZE = 16.0_f32

  # UI.ttf is produced by `make fonts` (extras/fonts/Makefile) and has
  # already been subsetted to exactly the codepoints Gui::Strings and
  # the Spectrum keycap array reference. A wide range here just tells
  # ImGui "bake whatever the font has"; the font's own cmap is the
  # authoritative gate. UInt32 because the vendored cimgui is built
  # with IMGUI_USE_WCHAR32 - required for codepoints above U+FFFF.
  GLYPH_RANGES = StaticArray[0x0020_u32, 0x10FFFF_u32, 0_u32]

  @emu : Api::TellyPeppr
  @window : Pointer(Void)
  @renderer : Gui::Renderer
  @ulax_display : Bool = false
  @audio : Gui::Audio
  @audio_pipeline : Gui::AudioPipeline
  @running : Bool = true
  @fullscreen : Bool = false
  # Saved windowed-mode geometry, restored on fullscreen-off.
  @windowed_x : Int32 = 0
  @windowed_y : Int32 = 0
  @windowed_w : Int32 = INITIAL_PX_W
  @windowed_h : Int32 = INITIAL_PX_H
  @panels : Gui::ImGuiPanels
  @config : Config::Settings
  @ini_path : String

  # Polled key states from the previous frame, used for edge detection
  # - both for the Spectrum matrix (KEYMAP entries) and our hotkeys.
  @prev_key_down : Hash(Int32, Bool) = Hash(Int32, Bool).new

  # Per-frame state used by the run loop (initialized at the start of `run`).
  @speed_frames : Int32 = 0
  @speed_sample_at : Time::Instant = Time.instant
  @last_render_at : Time::Instant = Time.instant
  @prev_tape_playing : Bool = false
  # Separate tape-playing tracker for the record-on-tape-end trigger (kept
  # distinct from @prev_tape_playing, which the turbo/fast-load path owns).
  @rec_tape_was_playing : Bool = false
  # Per-frame forward PCM ({frame_index, samples}) retained while recording so
  # rewind can play it back reversed. Bounded to REWIND_AUDIO_MAX_FRAMES.
  @rewind_pcm : Deque(Tuple(Int32, Array(Float32))) = Deque(Tuple(Int32, Array(Float32))).new

  # Wall-clock frame schedule. @frame_period is derived from the emulated machine's CPU clock
  # (frame_tstates / machine_clock_hz) divided by the panels' target speed, so 48K at 100% paces at
  # 50.080 Hz, at 200% paces at 100.16 Hz, etc. @next_frame_at is the monotonic instant the next
  # frame is *due*; pace_frame sleeps to it.
  @frame_period : Time::Span = Time::Span.zero
  @next_frame_at : Time::Instant = Time.instant
  # Wall-clock deadline for the next outer loop iteration under turbo. Self-
  # corrects: pace_to_gui_deadline snaps it forward if we've fallen behind.
  @next_gui_at : Time::Instant = Time.instant
  # Whether vsync is currently off. It is off only under turbo, so that the
  # buffer swap does not wait for the display refresh.
  @vsync_off : Bool = false
  @base_ns_per_frame : Int64 = 0_i64
  @applied_target_pct : Float32 = 100.0_f32

  # Drift corrector state. @audio_correction_hz is added to SAMPLE_RATE before passing to the mixer,
  # so the mixer believes the sink rate is slightly faster or slower than nominal. Positive when the
  # audio ring buffer is below setpoint (produce more samples), negative when above.
  @audio_correction_hz : Int32 = 0
  @audio_correction_at : Time::Instant = Time.instant

  # Optional .escript runner driven from the run loop. When set, after each
  # emulated frame the runner fires any due events; on `Stop` / `StoppedAtPc`
  # we pause the CPU (panels.paused = true) so the user can inspect state.
  @script_runner : Escript::Runner?

  # The file the user most-recently chose as the "active game" - the snapshot/tape/disk they loaded
  # through the file browser, drag-and-drop, Recent menu, or the CLI. Quick-save slots are scoped to
  # this file's stem so loading a slot doesn't reshuffle the slot directory under the slot's own
  # filename. Preserved across slot loads.
  @active_source : String? = nil

  # Per-app scratch buffer that holds the gigascreen blend; sized to
  # match the active composite framebuffer (machine-dependent).
  @blend_buf : Bytes? = nil

  def attach_script_runner(runner : Escript::Runner) : Nil
    @script_runner = runner
  end

  def initialize(@emu : Api::TellyPeppr, @config : Config::Settings = Config::Settings.load)
    @ini_path = Config::Settings.ini_path
    {% if flag?(:crash_log) %}
      Config::CrashLog.context = -> { "machine: #{@emu.model}\nlast file: #{@emu.last_loaded_path || "-"}" }
    {% end %}
    Dir.mkdir_p(Config::Settings.config_dir)
    abort "GLFW init failed" if LibGLFW.init == 0

    LibGLFW.window_hint(LibGLFW::CLIENT_API, LibGLFW::OPENGL_API)
    LibGLFW.window_hint(LibGLFW::CONTEXT_VERSION_MAJOR, 3)
    LibGLFW.window_hint(LibGLFW::CONTEXT_VERSION_MINOR, 2)
    LibGLFW.window_hint(LibGLFW::OPENGL_PROFILE, LibGLFW::OPENGL_CORE_PROFILE)
    LibGLFW.window_hint(LibGLFW::OPENGL_FORWARD_COMPAT, LibGLFW::TRUE)

    @window = LibGLFW.create_window(INITIAL_PX_W, INITIAL_PX_H,
      Gui::Strings::Machine.display_name(@emu.model).to_unsafe, nil, nil)
    abort "GLFW window failed" if @window.null?
    LibGLFW.make_context_current(@window)
    # Adaptive vsync isn't available on all platforms; vsync (1) is fine
    # - frame pacing is governed by `pace_frame`, not the swap interval.
    LibGLFW.swap_interval(1)

    restore_window_geometry

    @renderer = build_renderer_for(@emu.ula)
    @audio = Gui::Audio.new(SAMPLE_RATE)
    @audio_pipeline = Gui::AudioPipeline.new(@audio, MAX_SAMPLES_PER_FRAME, AUDIO_SKIP_FILL_SAMPLES)
    @panels = Gui::ImGuiPanels.new
    hydrate_panels_from_config
    @active_source = @emu.last_loaded_path

    # The Settings panel only pushes @panels.volume into the ULA while it's open, so seed the live
    # mixer here in case the user kept the panel closed last session.
    @emu.ula.master_volume = @panels.volume.to_f32 / 100

    init_imgui

    # CLI media override - runs after init_imgui has restored the saved panel-visibility flags from
    # imgui-docking.ini, so a tape/disk passed on the command line still opens its panel even if the
    # user closed it last session.
    @panels.show_storage_window(:tape) if @emu.tape
    if @emu.disk
      @panels.show_storage_window(@emu.beta_fdc ? :betadisk : :floppy)
    end

    toggle_fullscreen if @config.fullscreen?
  end

  # Class-level slot for the GLFW drag-and-drop callback. The callback must
  # be a non-closure (no captured locals) since GLFW retains it as a raw
  # function pointer; writing to a class var keeps the proc body
  # environment empty.
  @@dropped_path : String? = nil

  def self.dropped_path=(path : String) : Nil
    @@dropped_path = path
  end

  def self.consume_dropped_path : String?
    path = @@dropped_path
    @@dropped_path = nil
    path
  end

  # The running instance, so the GLFW window-refresh callback (a non-capturing
  # C function pointer) can reach it to redraw during a live resize.
  @@instance : Gui::App? = nil

  def self.render_current_during_resize : Nil
    @@instance.try(&.render_during_resize)
  end

  private def init_imgui : Nil
    LibImGui.create_context(nil)
    LibImGui.style_colors_dark(nil)

    io = LibImGui.get_io

    flags_ptr = (io + LibImGui::IMGUI_IO_CONFIG_FLAGS_OFFSET).as(Pointer(Int32))
    flags_ptr.value = flags_ptr.value | LibImGui::ImGuiConfigFlags_DockingEnable

    ini_ptr = (io + LibImGui::IMGUI_IO_INI_FILENAME_OFFSET).as(Pointer(Pointer(UInt8)))
    ini_ptr.value = @ini_path.to_unsafe

    Gui::ImGuiSettingsHandler.register(@panels)
    LibImGui.load_ini_settings_from_disk(@ini_path.to_unsafe)

    if File.exists?(FONT_PATH)
      atlas = (io + LibImGui::IMGUI_IO_FONTS_OFFSET).as(Pointer(Pointer(Void))).value
      LibImGui.font_atlas_add_font_from_file(atlas, FONT_PATH, FONT_SIZE,
        nil, GLYPH_RANGES.to_unsafe.as(Void*))
    end

    LibImGui.impl_glfw_init_for_opengl(@window, true) ||
      abort "ImGui GLFW backend init failed"
    LibImGui.impl_opengl3_init("#version 150".to_unsafe) ||
      abort "ImGui OpenGL3 backend init failed"

    # Drag-and-drop: drop a snapshot/tape/disk onto the window to load
    # it. Callback runs from inside LibGLFW.poll_events; the main loop
    # consumes the path on the same frame and routes it through the
    # regular load pipeline (including the machine-mismatch popup).
    LibGLFW.set_drop_callback(@window, ->(_window : Pointer(Void), count : Int32, paths : UInt8**) {
      if count > 0
        first = paths[0]
        Gui::App.dropped_path = String.new(first) unless first.null?
      end
      nil
    })

    # Redraw during live resize: on macOS the OS runs a modal loop that blocks
    # poll_events, so the run loop can't produce frames and the last one is
    # stretched. GLFW fires this refresh callback inside that loop, letting us
    # re-render at the new size.
    LibGLFW.set_window_refresh_callback(@window, ->(_window : Pointer(Void)) {
      Gui::App.render_current_during_resize
      nil
    })
  end

  # A file the OS opened with the app (Finder "Open With", Dock drop) is
  # loaded like a dropped one.
  private def poll_os_open_file : Nil
    {% if flag?(:darwin) %}
      if opened = LibMacOpen.take
        Gui::App.dropped_path = String.new(opened)
      end
    {% end %}
  end

  # ameba:disable Metrics/CyclomaticComplexity
  def run : Nil
    @@instance = self
    ula = @emu.ula
    cpu = @emu.cpu
    frame_tstates = ula.frame_tstates.to_i64
    # A recording loaded at launch has set the frame start itself: its first
    # frame can begin part-way into a frame.
    @emu.ula_frame_boundary = cpu.tstates unless @emu.rzx_player
    ula_frame_boundary = @emu.ula_frame_boundary
    @speed_frames = 0
    @speed_sample_at = Time.instant
    # Initialise far enough in the past that the first iteration renders.
    @last_render_at = Time.instant - RENDER_WALL_INTERVAL
    @prev_tape_playing = false
    @rec_tape_was_playing = @emu.tape.try(&.playing?) || false
    @rewind_pcm.clear

    @base_ns_per_frame = (frame_tstates * 1_000_000_000_i64) // ula.machine_clock_hz.to_i64
    @applied_target_pct = @panels.target_speed_pct
    @frame_period = compute_frame_period(@base_ns_per_frame, @applied_target_pct)
    @next_frame_at = Time.instant + @frame_period
    @next_gui_at = Time.instant + TURBO_GUI_PERIOD

    # Auto-start recording at launch if enabled (fresh boot / loaded media).
    autostart_recording(:start)

    while @running && LibGLFW.window_should_close(@window) == 0
      turbo = @panels.turbo?
      if turbo != @vsync_off
        LibGLFW.swap_interval(turbo ? 0 : 1)
        @vsync_off = turbo
      end

      apply_speed_change(@panels.target_speed_pct)

      poll_events

      if req = @panels.consume_machine_switch_request
        switch_machine(req)
        ula = @emu.ula
        cpu = @emu.cpu
        frame_tstates = ula.frame_tstates.to_i64
        ula_frame_boundary = cpu.tstates
        @emu.ula_frame_boundary = ula_frame_boundary
        @base_ns_per_frame = (frame_tstates * 1_000_000_000_i64) // ula.machine_clock_hz.to_i64
        @frame_period = compute_frame_period(@base_ns_per_frame, @applied_target_pct)
        @next_frame_at = Time.instant + @frame_period
        # Machine change / hard reset built a fresh @emu; auto-start recording
        # on the new machine if that trigger is enabled.
        autostart_recording(:reset)
      end

      # Manual recording transport (Start / Stop / Restart) from the panel.
      service_recording_transport

      # Auto-start recording when a tape reaches its end, if enabled.
      maybe_record_on_tape_end

      poll_os_open_file

      if dropped = Gui::App.consume_dropped_path
        @panels.browser_dir = File.dirname(dropped) if File.exists?(dropped)
        load_path(dropped)
      end

      if path = @panels.consume_browser_load_request
        load_path(path)
      end

      open_save_state_browser if @panels.consume_save_state_request

      if path = @panels.consume_browser_save_request
        save_state_path(path)
      end

      if path = @panels.consume_recording_save_request
        save_recording_path(path)
      end

      LibGLFW.set_window_should_close(@window, 1) if @panels.consume_quit_request

      paused = @panels.paused?

      # Hold-to-rewind: while the rewind key is down (live recording, not
      # paused / browsing), scrub backward instead of running forward.
      # Reverse speed mirrors forward speed by reusing the same pace/burst
      # structure: one step per paced iteration (speed-scaled by @frame_period)
      # outside turbo, or a backward burst until the GUI deadline under
      # turbo. Releasing branches the recording and resumes live play.
      rewind_consumed = false
      if !paused && rewind_key_held? && @emu.recording?
        @emu.enter_rewind unless @emu.rewinding?
        if turbo
          loop do
            break unless @emu.rewind_step
            @speed_frames += 1
            break if Time.instant >= @next_gui_at
          end
        else
          @emu.rewind_step
          @speed_frames += 1
        end
        ula_frame_boundary = @emu.ula_frame_boundary
        rewind_consumed = true
      elsif @emu.rewinding?
        @emu.exit_rewind
        ula_frame_boundary = @emu.ula_frame_boundary
      end

      if paused
        # While paused, keep draining an in-flight RZX seek so live scrubber
        # preview works (the user is paused, expects the display to follow
        # the slider). One tick per outer iteration is enough - tick_rzx_seek
        # already bursts internally up to `RZX_SEEK_FRAMES_PER_TICK`.
        if @emu.rzx_seeking?
          @emu.tick_rzx_seek(Api::TellyPeppr::RZX_SEEK_FRAMES_PER_TICK)
        end
        # :run_frame / step actions invoke Api::TellyPeppr methods that mutate its internal boundary;
        # mirror that back into the local so the next unpaused frame resumes from the right place.
        ula_frame_boundary = @emu.ula_frame_boundary
      elsif rewind_consumed
        # Rewind already advanced the machine backward this iteration.
      elsif @emu.rzx_seeking?
        # Async RZX scrub: chip away at the seek target. The seek path bursts
        # internally; one outer iteration per tick keeps the GUI responsive
        # without nesting a second burst on top of `RZX_SEEK_FRAMES_PER_TICK`.
        @emu.tick_rzx_seek(Api::TellyPeppr::RZX_SEEK_FRAMES_PER_TICK)
        ula_frame_boundary = @emu.ula_frame_boundary
      else
        # Live emulation or RZX playback. Under turbo, run emulator frames
        # until the GUI deadline (`@next_gui_at`); outside turbo the loop
        # exits after one frame. `ula.end_frame` lives inside the live path
        # because `run_emulation_frame` doesn't call it (unlike
        # `@emu.run_frame`, which already advances the ULA frame counter
        # internally).
        loop do
          if @emu.rzx_player || @emu.board
            # The emulator owns the frame start during playback (loading the
            # recording and jumping inside it both set it) and runs the four
            # ZX-Poly CPUs itself.
            @emu.run_frame
            ula_frame_boundary = @emu.ula_frame_boundary
            @speed_frames += 1
            if @emu.rzx_at_end?
              @panels.paused = true
              break
            end
          else
            ula_frame_boundary = run_emulation_frame(cpu, ula, ula_frame_boundary, frame_tstates)
            @emu.ula_frame_boundary = ula_frame_boundary
            ula.end_frame
            @speed_frames += 1
          end
          break unless turbo
          break if Time.instant >= @next_gui_at
        end
      end

      tick_script_runner(unless_paused: paused)

      @emu.tape_traps_enabled = @panels.tape_traps?
      turbo = auto_fast_load_tick(turbo)
      update_speed_multiplier unless paused
      # Live audio, or reversed audio while rewinding. Turbo (either
      # direction) stays muted, as forward turbo already does.
      if !turbo && !paused
        @emu.rewinding? ? queue_rewind_audio : queue_audio_frame(ula, frame_tstates)
      end

      render_if_needed(ula, frame_tstates, ula_frame_boundary, paused)

      if turbo
        pace_to_gui_deadline
      else
        pace_frame
      end
    end

    cleanup
  end

  private def cleanup : Nil
    # Capture config before destroying the window - monitor enumeration
    # and window-position queries need a live GLFW state.
    save_config
    LibImGui.impl_opengl3_shutdown
    LibImGui.impl_glfw_shutdown
    LibImGui.destroy_context(nil)
    @audio.cleanup
    @renderer.cleanup
    LibGLFW.destroy_window(@window)
    LibGLFW.terminate
  end
end
