# Help / keyboard-shortcuts cheat sheet window.

class Gui::ImGuiPanels
  def draw_help_window(dockspace_id : UInt32) : Nil
    return unless @help_window_open
    place_panel_window_default(dockspace_id)

    flags = panel_appearing_flags | LibImGui::ImGuiWindowFlags_AlwaysAutoResize
    if LibImGui.begin_window(Gui::Strings::Windows::HELP, pointerof(@help_window_open), flags)
      ig_text(Gui::Strings::Help::HOTKEYS)
      LibImGui.separator
      LibImGui.spacing

      table_flags = LibImGui::ImGuiTableFlags_RowBg
      outer = LibImGui::ImVec2.new(x: 380_f32, y: 0_f32)
      if LibImGui.begin_table("##help_table", 2, table_flags, outer, 0_f32)
        LibImGui.table_setup_column(Gui::Strings::Tables::HELP_KEY,
          LibImGui::ImGuiTableColumnFlags_WidthFixed, 80_f32, 0_u32)
        LibImGui.table_setup_column(Gui::Strings::Tables::HELP_ACTION,
          LibImGui::ImGuiTableColumnFlags_WidthStretch, 0_f32, 0_u32)
        Gui::Strings::Help::SHORTCUTS.each do |(key, action)|
          LibImGui.table_next_row(0, 0_f32)
          LibImGui.table_next_column
          ig_text(key)
          LibImGui.table_next_column
          ig_text(action)
        end
        LibImGui.end_table
      end

      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing
      ig_text(Gui::Strings::Keyboard::MAPPING_HEADER)
      ig_text(Gui::Strings::Keyboard::SHIFT_LINE)
      ig_text(Gui::Strings::Keyboard::CTRL_LINE)
      ig_text(Gui::Strings::Keyboard::ENTER_LINE)
      ig_text(Gui::Strings::Keyboard::SPACE_LINE)
      if joystick_keyboard_fallback_engaged?
        LibImGui.spacing
        push_text_color(HINT_TEXT_GRAY)
        ig_text(Gui::Strings::Keyboard::JOYSTICK_FALLBACK_1)
        ig_text(Gui::Strings::Keyboard::JOYSTICK_FALLBACK_2)
        ig_text(Gui::Strings::Keyboard::JOYSTICK_FALLBACK_3)
        LibImGui.pop_style_color(1)
      end
    end
    LibImGui.end_window
  end
end
