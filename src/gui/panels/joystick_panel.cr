# Joystick window: enable/disable interface types, gamepad selector,
# deadzone slider, keyboard fallback, and live status indicators.

class Gui::ImGuiPanels
  @gamepad_combo_idx : Int32 = 0

  def draw_joystick_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @joystick_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::JOYSTICKS, pointerof(@joystick_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu

      ig_text(Gui::Strings::Joystick::EMULATED_INTERFACES)
      LibImGui.spacing
      draw_joystick_type_checkbox(Gui::Strings::Joystick::TYPE_KEMPSTON, pointerof(@joystick_kempston))
      draw_joystick_type_checkbox(Gui::Strings::Joystick::TYPE_SINCLAIR_1, pointerof(@joystick_sinclair1))
      draw_joystick_type_checkbox(Gui::Strings::Joystick::TYPE_SINCLAIR_2, pointerof(@joystick_sinclair2))
      draw_joystick_type_checkbox(Gui::Strings::Joystick::TYPE_CURSOR, pointerof(@joystick_cursor))

      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing
      ig_text(Gui::Strings::Joystick::HOST_GAMEPAD)
      LibImGui.spacing
      draw_gamepad_combo

      LibImGui.spacing
      LibImGui.set_next_item_width(px(180))
      LibImGui.slider_float(Gui::Strings::Joystick::DEADZONE, pointerof(@joystick_deadzone),
        0_f32, 0.5_f32, "%.2f", 0)

      LibImGui.spacing
      LibImGui.checkbox(Gui::Strings::Checkboxes::KEYBOARD_FALLBACK,
        pointerof(@joystick_keyboard_fallback))

      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing
      ig_text(Gui::Strings::Joystick::INPUT)
      LibImGui.spacing
      draw_joystick_status_row(emu)
    end
    LibImGui.end_window
  end

  private def draw_joystick_type_checkbox(name : String, value_ptr : Pointer(Bool)) : Nil
    LibImGui.checkbox(name, value_ptr)
    if desc = Gui::Strings::Joystick::TYPE_DESCRIPTIONS[name]?
      LibImGui.same_line(0, px(12))
      push_text_color(HINT_TEXT_GRAY)
      ig_text(desc)
      LibImGui.pop_style_color(1)
    end
  end

  private def draw_gamepad_combo : Nil
    entries = [{-1, Gui::Strings::Joystick::GAMEPAD_AUTO}] of {Int32, String}
    (LibGLFW::JOYSTICK_1..LibGLFW::JOYSTICK_16).each do |jid|
      next if LibGLFW.joystick_present(jid) == 0
      next if LibGLFW.joystick_is_gamepad(jid) == 0
      name_ptr = LibGLFW.get_gamepad_name(jid)
      name = name_ptr.null? ? (Gui::Strings::Joystick::GAMEPAD_UNNAMED_FMT % jid) : String.new(name_ptr)
      entries << {jid, Gui::Strings::Joystick::GAMEPAD_LABEL_FMT % {jid, name}}
    end
    if entries.size == 1
      push_text_color(HINT_TEXT_GRAY)
      ig_text(Gui::Strings::Joystick::NO_GAMEPADS)
      LibImGui.pop_style_color(1)
      return
    end

    @gamepad_combo_idx = entries.index { |(jid, _)| jid == @joystick_gamepad_index } || 0
    items = String.build do |io|
      entries.each do |(_, label)|
        io << label
        io << '\u{0}'
      end
    end
    LibImGui.set_next_item_width(px(280))
    if LibImGui.combo("##gamepad", pointerof(@gamepad_combo_idx),
         items.to_unsafe, -1)
      @joystick_gamepad_index = entries[@gamepad_combo_idx][0]
    end
  end

  private def draw_joystick_status_row(emu : Api::TellyPeppr) : Nil
    host = emu.joystick.host
    held = {host.left?, host.right?, host.up?, host.down?, host.fire?}
    Gui::Strings::Joystick::STATUS_GLYPHS.each_with_index do |glyph, i|
      LibImGui.same_line(0, px(8)) if i > 0
      push_text_color(held[i] ? STATUS_ON : STATUS_OFF)
      ig_text(glyph)
      LibImGui.pop_style_color(1)
    end
  end
end
