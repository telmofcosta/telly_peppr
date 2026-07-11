# Input polling: GLFW events, hotkeys, Spectrum keyboard matrix, joysticks/gamepads.
#
# poll_events is the single-frame entry point called from the run loop. It drains
# GLFW events, then polls hotkeys (F-keys for emulator control), the Spectrum keyboard
# matrix (KEYMAP), and joysticks/gamepads.

class Gui::App
  # Drain GLFW events into ImGui's GLFW backend (which we installed with install_callbacks=true),
  # then poll our own keys against the last frame's state to drive both the Spectrum matrix
  # (KEYDOWN/KEYUP edges) and the F-key emulator hotkeys.
  private def poll_events : Nil
    LibGLFW.poll_events
    poll_rewind_key_capture
    poll_hotkeys
    poll_spectrum_keys
    poll_spectrum_joysticks
  end

  # True while the configured rewind key is held down and the emulator has
  # keyboard focus (not while the file browser or a rebind capture is up).
  private def rewind_key_held? : Bool
    return false if @panels.browser_open? || @panels.rewind_key_capturing?
    LibGLFW.get_key(@window, @panels.rewind_key) == LibGLFW::PRESS
  end

  # Valid GLFW keycodes offered for the rewind rebind. Explicit codes (not a
  # blind range) so no GLFW_INVALID_ENUM is ever raised: printable keys
  # (space, punctuation incl. brackets, digits, letters, grave), the common
  # navigation/editing keys, F1-F12, and the modifiers. Escape (256) is
  # omitted on purpose - it cancels the capture.
  REWIND_CAPTURE_KEYS =
    ([32, 39, 44, 45, 46, 47, 59, 61, 91, 92, 93, 96] +
      (48..57).to_a + (65..90).to_a + # digits, letters
      (257..269).to_a +               # enter, tab, backspace, insert, delete, arrows, page/home/end
      [280] + (290..301).to_a +       # caps lock, F1-F12
      (340..348).to_a).uniq           # shifts, ctrls, alts, supers, menu

  # While the recording panel is waiting for a rebind, bind the first key
  # pressed (Esc cancels). Only valid GLFW keycodes are scanned so no
  # GLFW_INVALID_ENUM noise is generated.
  private def poll_rewind_key_capture : Nil
    return unless @panels.rewind_key_capturing?
    if LibGLFW.get_key(@window, LibGLFW::KEY_ESCAPE) == LibGLFW::PRESS
      @panels.rewind_key_capturing = false
      return
    end
    REWIND_CAPTURE_KEYS.each do |code|
      next if LibGLFW.get_key(@window, code) != LibGLFW::PRESS
      @panels.rewind_key = code
      @panels.rewind_key_capturing = false
      return
    end
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def poll_hotkeys : Nil
    HOTKEYS.each do |key|
      down = LibGLFW.get_key(@window, key) == LibGLFW::PRESS
      was_down = @prev_key_down[key]? || false
      @prev_key_down[key] = down
      next if !down || was_down # edge: just pressed
      case key
      when LibGLFW::KEY_F1     then @panels.toggle_help_window
      when LibGLFW::KEY_F2     then @panels.toggle_turbo
      when LibGLFW::KEY_F4     then @panels.request_fit_focused
      when LibGLFW::KEY_F5     then @panels.toggle_full_display
      when LibGLFW::KEY_F6     then @panels.toggle_pause(@emu)
      when LibGLFW::KEY_F7     then open_save_state_browser
      when LibGLFW::KEY_F11    then toggle_fullscreen
      when LibGLFW::KEY_ESCAPE then @panels.toggle_full_display if @panels.full_display?
      end
    end
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def poll_spectrum_keys : Nil
    # While the file browser is open the GUI owns the keyboard - don't drive the
    # Spectrum matrix, and release anything still held so no bit gets stuck.
    if @panels.browser_open?
      release_held_spectrum_keys
      return
    end

    suppressed = joystick_keyboard_fallback_active? ? KBD_FALLBACK_SUPPRESSED_KEYS : nil
    rewind_key = @panels.rewind_key
    Gui::KeyboardMap::KEYMAP.each do |key, positions|
      # If the rewind key is bound to a matrix key, keep it out of the matrix
      # so holding it rewinds instead of typing. Release any stuck bit first.
      if key == rewind_key
        if @prev_key_down[key]?
          positions.each { |(row, bit)| @emu.ula.key_up(row, bit) }
          @prev_key_down[key] = false
        end
        next
      end
      down = LibGLFW.get_key(@window, key) == LibGLFW::PRESS
      # When the keyboard joystick fallback is engaged, Right Ctrl is the fire key and the arrow
      # keys drive the joystick - suppress them from the normal keyboard pipeline so the user isn't
      # simultaneously typing CAPS+5/SYMBOL SHIFT in BASIC. Left Ctrl still works for SYMBOL SHIFT.
      if suppressed && suppressed.includes?(key)
        # Force a release if it was down on the previous frame, so a
        # toggle of the fallback doesn't leave matrix bits stuck.
        if @prev_key_down[key]?
          positions.each { |(row, bit)| @emu.ula.key_up(row, bit) }
          @prev_key_down[key] = false
        end
        next
      end
      was_down = @prev_key_down[key]? || false
      next if down == was_down
      @prev_key_down[key] = down
      if down
        positions.each { |(row, bit)| @emu.ula.key_down(row, bit) }
      else
        positions.each { |(row, bit)| @emu.ula.key_up(row, bit) }
      end
    end
  end

  # Sends key_up for every Spectrum key currently marked as held, clearing the
  # tracked state. Used when input focus leaves the emulator (e.g. the browser
  # opens) so held keys don't stay stuck in the matrix.
  private def release_held_spectrum_keys : Nil
    Gui::KeyboardMap::KEYMAP.each do |key, positions|
      next unless @prev_key_down[key]?
      positions.each { |(row, bit)| @emu.ula.key_up(row, bit) }
      @prev_key_down[key] = false
    end
  end

  KBD_FALLBACK_SUPPRESSED_KEYS = {
    LibGLFW::KEY_RIGHT_CONTROL,
    LibGLFW::KEY_UP,
    LibGLFW::KEY_DOWN,
    LibGLFW::KEY_LEFT,
    LibGLFW::KEY_RIGHT,
  }

  # True when joystick keyboard fallback should drive the matrix: at least one ZX joystick type is
  # enabled, fallback is on, and no gamepad is currently usable.
  private def joystick_keyboard_fallback_active? : Bool
    return false unless @panels.joystick_keyboard_fallback?
    return false unless joystick_any_type_enabled?
    !active_gamepad?
  end

  private def joystick_any_type_enabled? : Bool
    @panels.joystick_kempston? || @panels.joystick_sinclair1? ||
      @panels.joystick_sinclair2? || @panels.joystick_cursor?
  end

  # Returns the GLFW joystick slot to use, or nil if none is usable. Picks the configured index when
  # valid; falls back to the first present-and-gamepad slot otherwise.
  private def active_gamepad? : Int32?
    requested = @panels.joystick_gamepad_index
    if requested >= 0 && requested <= LibGLFW::JOYSTICK_16
      return requested if gamepad_usable?(requested)
    end
    (LibGLFW::JOYSTICK_1..LibGLFW::JOYSTICK_16).each do |jid|
      return jid if gamepad_usable?(jid)
    end
    nil
  end

  private def gamepad_usable?(jid : Int32) : Bool
    LibGLFW.joystick_present(jid) != 0 &&
      LibGLFW.joystick_is_gamepad(jid) != 0
  end

  private def poll_spectrum_joysticks : Nil
    joy = @emu.joystick
    apply_joystick_enabled(joy)

    if jid = active_gamepad?
      host = read_gamepad_host_input(jid)
    elsif !@panels.browser_open? && @panels.joystick_keyboard_fallback? && joystick_any_type_enabled?
      host = read_keyboard_host_input
    else
      host = Spectrum::Input::Joystick::HostInput.new
    end

    joy.update(host)
  end

  private def apply_joystick_enabled(joy : Spectrum::Input::Joystick) : Nil
    desired = [] of Spectrum::Input::Joystick::Type
    desired << Spectrum::Input::Joystick::Type::Kempston if @panels.joystick_kempston?
    desired << Spectrum::Input::Joystick::Type::Sinclair1 if @panels.joystick_sinclair1?
    desired << Spectrum::Input::Joystick::Type::Sinclair2 if @panels.joystick_sinclair2?
    desired << Spectrum::Input::Joystick::Type::Cursor if @panels.joystick_cursor?
    if joy.enabled != desired
      # Drop any held matrix bits from the previous configuration before
      # we change which types push to the matrix.
      joy.release_all
      joy.enabled = desired
    end
  end

  private def read_gamepad_host_input(jid : Int32) : Spectrum::Input::Joystick::HostInput
    state = uninitialized LibGLFW::GamepadState
    return Spectrum::Input::Joystick::HostInput.new if LibGLFW.get_gamepad_state(jid, pointerof(state)) == 0
    deadzone = @panels.joystick_deadzone
    lx = state.axes[LibGLFW::GAMEPAD_AXIS_LEFT_X]
    ly = state.axes[LibGLFW::GAMEPAD_AXIS_LEFT_Y]
    Spectrum::Input::Joystick::HostInput.new(
      up: state.buttons[LibGLFW::GAMEPAD_BUTTON_DPAD_UP] == LibGLFW::PRESS || ly < -deadzone,
      down: state.buttons[LibGLFW::GAMEPAD_BUTTON_DPAD_DOWN] == LibGLFW::PRESS || ly > deadzone,
      left: state.buttons[LibGLFW::GAMEPAD_BUTTON_DPAD_LEFT] == LibGLFW::PRESS || lx < -deadzone,
      right: state.buttons[LibGLFW::GAMEPAD_BUTTON_DPAD_RIGHT] == LibGLFW::PRESS || lx > deadzone,
      # Either face button counts as fire - most pads use A for primary action; B is a common
      # alternate. Trigger/shoulder buttons are left for a later remap pass.
      fire: state.buttons[LibGLFW::GAMEPAD_BUTTON_A] == LibGLFW::PRESS ||
            state.buttons[LibGLFW::GAMEPAD_BUTTON_B] == LibGLFW::PRESS,
    )
  end

  private def read_keyboard_host_input : Spectrum::Input::Joystick::HostInput
    Spectrum::Input::Joystick::HostInput.new(
      up: LibGLFW.get_key(@window, LibGLFW::KEY_UP) == LibGLFW::PRESS,
      down: LibGLFW.get_key(@window, LibGLFW::KEY_DOWN) == LibGLFW::PRESS,
      left: LibGLFW.get_key(@window, LibGLFW::KEY_LEFT) == LibGLFW::PRESS,
      right: LibGLFW.get_key(@window, LibGLFW::KEY_RIGHT) == LibGLFW::PRESS,
      fire: LibGLFW.get_key(@window, LibGLFW::KEY_RIGHT_CONTROL) == LibGLFW::PRESS,
    )
  end
end
