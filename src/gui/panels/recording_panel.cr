# Recording window: transport + status for background RZX capture (which is
# what enables rewind and saving). The user drives it with Start / Stop /
# Restart; auto-start triggers and the rewind-key rebind live in collapsibles.
# Capture itself runs in the emulator; this window only reflects state and
# emits transport requests (consumed by App#service_recording_transport).

class Gui::ImGuiPanels
  REC_TRANSPORT_BTN_W = 72_f32

  def draw_recording_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @recording_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::RECORDING, pointerof(@recording_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu
      draw_recording_body(emu)
    end
    LibImGui.end_window
  end

  private def draw_recording_body(emu : Api::TellyPeppr) : Nil
    recording = emu.recording?
    playback = !emu.rzx_player.nil?

    draw_recording_status(recording, playback)

    frames = emu.recording_frame_count
    ig_text(Gui::Strings::Recording::CAPTURED_FMT % {frames, recorded_seconds(emu, frames)})

    # Capability caption: recording is what unlocks rewind + save.
    caption =
      if recording
        Gui::Strings::Recording::CAPABILITY_ON_FMT % rewind_key_label(@rewind_key)
      else
        Gui::Strings::Recording::CAPABILITY_OFF
      end
    LibImGui.text_colored(HINT_TEXT_GRAY, caption.to_unsafe)

    LibImGui.spacing
    LibImGui.begin_disabled(!recording || frames == 0)
    if LibImGui.button(Gui::Strings::Recording::SAVE_RZX, LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
      open_save_recording_browser(default_recording_filename(emu))
    end
    LibImGui.end_disabled

    LibImGui.separator
    LibImGui.spacing
    draw_recording_transport(recording, playback)

    LibImGui.spacing
    draw_recording_autostart
    draw_recording_controls
  end

  private def draw_recording_status(recording : Bool, playback : Bool) : Nil
    if playback
      LibImGui.text_colored(STATUS_OFF, Gui::Strings::Recording::STATUS_PLAYBACK.to_unsafe)
    elsif recording
      LibImGui.text_colored(REC_DOT_COLOR, Gui::Strings::Recording::DOT.to_unsafe)
      LibImGui.same_line(0, px(6))
      ig_text(Gui::Strings::Recording::STATUS_RECORDING)
    else
      LibImGui.text_colored(STATUS_OFF, Gui::Strings::Recording::STATUS_IDLE.to_unsafe)
    end
  end

  private def draw_recording_transport(recording : Bool, playback : Bool) : Nil
    LibImGui.begin_disabled(recording || playback)
    request_recording_action(:start) if LibImGui.button(Gui::Strings::Recording::START, rec_transport_btn)
    LibImGui.end_disabled

    LibImGui.same_line(0, px(6))
    LibImGui.begin_disabled(!recording)
    request_recording_action(:stop) if LibImGui.button(Gui::Strings::Recording::STOP, rec_transport_btn)
    LibImGui.end_disabled

    LibImGui.same_line(0, px(6))
    LibImGui.begin_disabled(playback)
    request_recording_action(:restart) if LibImGui.button(Gui::Strings::Recording::RESTART, rec_transport_btn)
    LibImGui.end_disabled
  end

  private def draw_recording_autostart : Nil
    return unless LibImGui.collapsing_header(Gui::Strings::Recording::AUTOSTART, 0)
    LibImGui.checkbox(Gui::Strings::Recording::ON_START, pointerof(@record_on_start))
    LibImGui.checkbox(Gui::Strings::Recording::ON_RESET, pointerof(@record_on_reset))
    LibImGui.checkbox(Gui::Strings::Recording::ON_TAPE_END, pointerof(@record_on_tape_end))
    LibImGui.checkbox(Gui::Strings::Recording::ON_TAKE_CONTROL, pointerof(@record_on_take_control))
  end

  private def draw_recording_controls : Nil
    return unless LibImGui.collapsing_header(Gui::Strings::Recording::CONTROLS, 0)
    if @rewind_key_capturing
      ig_text(Gui::Strings::Recording::REWIND_CAPTURING)
    else
      ig_text(Gui::Strings::Recording::REWIND_KEY_FMT % rewind_key_label(@rewind_key))
      LibImGui.same_line(0, px(8))
      if LibImGui.button(Gui::Strings::Recording::SET_KEY, LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
        @rewind_key_capturing = true
      end
    end
  end

  # Recorded wall-time in seconds, from the machine's true frame rate.
  private def recorded_seconds(emu : Api::TellyPeppr, frames : Int32) : Float64
    ula = emu.ula
    fps = ula.machine_clock_hz.to_f64 / ula.frame_tstates.to_f64
    frames / fps
  end

  private def default_recording_filename(emu : Api::TellyPeppr) : String
    if loaded = emu.last_loaded_path
      "#{File.basename(loaded, File.extname(loaded))}.rzx"
    else
      "#{Gui::Strings::Windows::RECORDING.downcase}.rzx"
    end
  end

  # Fallback labels for non-printable keys (glfwGetKeyName returns NULL for
  # these). Printable keys are named by GLFW directly.
  REWIND_KEY_NAMES = {
    LibGLFW::KEY_SPACE         => "Space",
    LibGLFW::KEY_ENTER         => "Enter",
    LibGLFW::KEY_BACKSPACE     => "Backspace",
    LibGLFW::KEY_UP            => "Up",
    LibGLFW::KEY_DOWN          => "Down",
    LibGLFW::KEY_LEFT          => "Left",
    LibGLFW::KEY_RIGHT         => "Right",
    LibGLFW::KEY_LEFT_SHIFT    => "Shift",
    LibGLFW::KEY_RIGHT_SHIFT   => "Shift",
    LibGLFW::KEY_LEFT_CONTROL  => "Ctrl",
    LibGLFW::KEY_RIGHT_CONTROL => "Ctrl",
    LibGLFW::KEY_F3            => "F3",
    LibGLFW::KEY_F10           => "F10",
    LibGLFW::KEY_F12           => "F12",
  }

  # Friendly name for a GLFW keycode. glfwGetKeyName covers printable keys
  # (letters, digits, grave -> "`"); the rest fall back to REWIND_KEY_NAMES.
  private def rewind_key_label(code : Int32) : String
    ptr = LibGLFW.get_key_name(code, 0)
    return String.new(ptr).upcase unless ptr.null?
    REWIND_KEY_NAMES[code]? || "Key #{code}"
  end

  private def rec_transport_btn : LibImGui::ImVec2
    LibImGui::ImVec2.new(x: px(REC_TRANSPORT_BTN_W), y: 0_f32)
  end
end
