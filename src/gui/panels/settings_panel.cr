# Settings window: volume, border mode, tape/emulation options.

class Gui::ImGuiPanels
  @border_mode_combo_idx : Int32 = 0
  @gigascreen_combo_idx : Int32 = 0

  def draw_settings_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @settings_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::SETTINGS, pointerof(@settings_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu
      ig_text(Gui::Strings::Labels::VOLUME)
      LibImGui.slider_int("##volume", pointerof(@volume), 0, 100, "%d%%", 0)
      emu.ula.master_volume = @volume.to_f32 / 100

      LibImGui.spacing
      draw_border_mode_combo

      draw_gigascreen_mode_combo

      LibImGui.checkbox(Gui::Strings::Checkboxes::USE_TAPE_TRAPS, pointerof(@tape_traps))
      if LibImGui.begin_item_tooltip
        ig_text_multiline(Gui::Strings::Tooltips::USE_TAPE_TRAPS)
        LibImGui.end_tooltip
      end

      LibImGui.checkbox(Gui::Strings::Checkboxes::FAST_TAPE_LOADING, pointerof(@auto_fast_load))
      if LibImGui.begin_item_tooltip
        ig_text_multiline(Gui::Strings::Tooltips::FAST_TAPE_LOADING)
        LibImGui.end_tooltip
      end

      LibImGui.separator
      LibImGui.spacing

      LibImGui.checkbox(Gui::Strings::Checkboxes::AUTO_SWITCH_MACHINE,
        pointerof(@auto_switch_machine))
      if LibImGui.begin_item_tooltip
        ig_text_multiline(Gui::Strings::Tooltips::AUTO_SWITCH_MACHINE)
        LibImGui.end_tooltip
      end
    end
    LibImGui.end_window
  end

  private def draw_border_mode_combo : Nil
    ig_text(Gui::Strings::Labels::BORDER)
    @border_mode_combo_idx = case @border_mode
                             in Config::BorderMode::Full then 0
                             in Config::BorderMode::Half then 1
                             in Config::BorderMode::None then 2
                             end
    if LibImGui.combo("##border_mode", pointerof(@border_mode_combo_idx),
         Gui::Strings::Machine::BORDER_COMBO, -1)
      @border_mode = case @border_mode_combo_idx
                     when 1 then Config::BorderMode::Half
                     when 2 then Config::BorderMode::None
                     else        Config::BorderMode::Full
                     end
    end
  end

  private def draw_gigascreen_mode_combo : Nil
    ig_text(Gui::Strings::Labels::GIGASCREEN)
    @gigascreen_combo_idx = case @gigascreen_mode
                            in Config::GigascreenMode::Off       then 0
                            in Config::GigascreenMode::Sliding   then 1
                            in Config::GigascreenMode::Pair      then 2
                            in Config::GigascreenMode::Interlace then 3
                            end
    if LibImGui.combo("##gigascreen_mode", pointerof(@gigascreen_combo_idx),
         Gui::Strings::Machine::GIGASCREEN_COMBO, -1)
      @gigascreen_mode = case @gigascreen_combo_idx
                         when 1 then Config::GigascreenMode::Sliding
                         when 2 then Config::GigascreenMode::Pair
                         when 3 then Config::GigascreenMode::Interlace
                         else        Config::GigascreenMode::Off
                         end
    end
    if LibImGui.begin_item_tooltip
      ig_text_multiline(Gui::Strings::Tooltips::GIGASCREEN)
      LibImGui.end_tooltip
    end
  end
end
