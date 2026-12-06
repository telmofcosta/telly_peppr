# Main menu bar and sub-menus (File, Machine, View, Help).
# Drawn once per frame before the dockspace.

class Gui::ImGuiPanels
  def draw_main_menu_bar(emu : Api::TellyPeppr) : Nil
    return if @full_display
    return unless LibImGui.begin_main_menu_bar
    draw_file_menu(emu)
    draw_machine_menu(emu)
    draw_view_menu
    draw_help_menu
    LibImGui.end_main_menu_bar
  end

  private def draw_file_menu(emu : Api::TellyPeppr) : Nil
    return unless LibImGui.begin_menu(Gui::Strings::Menus::FILE, true)
    if LibImGui.menu_item(Gui::Strings::Menus::OPEN_DOT, Pointer(UInt8).null, false, true)
      open_load_browser
    end
    draw_recent_files_submenu
    LibImGui.separator
    if LibImGui.menu_item(Gui::Strings::Menus::SAVE_STATE_DOT, "F7", false, true)
      @save_state_request = true
    end
    LibImGui.separator
    if LibImGui.menu_item(Gui::Strings::Menus::EJECT_TAPE, Pointer(UInt8).null, false, !emu.tape.nil?)
      emu.ula.tape = nil
    end
    if LibImGui.menu_item(Gui::Strings::Menus::EJECT_DISK, Pointer(UInt8).null, false, !emu.disk.nil?)
      emu.disk_eject
    end
    LibImGui.separator
    if LibImGui.menu_item(Gui::Strings::Menus::QUIT, Pointer(UInt8).null, false, true)
      @quit_requested = true
    end
    LibImGui.end_menu
  end

  private def draw_recent_files_submenu : Nil
    enabled = !@recent_files.empty?
    return unless LibImGui.begin_menu(Gui::Strings::Menus::OPEN_RECENT, enabled)
    if enabled
      @recent_files.each do |path|
        missing = !File.exists?(path)
        LibImGui.begin_disabled(missing)
        label = File.basename(path)
        label += Gui::Strings::Menus::MISSING_SUFFIX if missing
        if LibImGui.menu_item(label, Pointer(UInt8).null, false, !missing)
          @browser_load_request = path
        end
        LibImGui.end_disabled
      end
      LibImGui.separator
      if LibImGui.menu_item(Gui::Strings::Menus::CLEAR_RECENT, Pointer(UInt8).null, false, true)
        @recent_files.clear
      end
    end
    LibImGui.end_menu
  end

  private def draw_machine_menu(emu : Api::TellyPeppr) : Nil
    return unless LibImGui.begin_menu(Gui::Strings::Menus::MACHINE, true)
    Gui::Strings::Machine::MENU_ITEMS.each do |(model, label)|
      selected = emu.model == model
      if LibImGui.menu_item(label, Pointer(UInt8).null, selected, true)
        @machine_switch_request = model unless selected
      end
    end
    LibImGui.separator
    if LibImGui.menu_item(Gui::Strings::Menus::HARD_RESET, Pointer(UInt8).null, false, true)
      @machine_switch_request = emu.model
    end
    LibImGui.end_menu
  end

  private def draw_view_menu : Nil
    return unless LibImGui.begin_menu(Gui::Strings::Menus::VIEW, true)
    draw_view_toggle(Gui::Strings::Menus::SETTINGS_TOGGLE, pointerof(@settings_window_open))
    draw_view_toggle(Gui::Strings::Menus::MACHINE_TOGGLE, pointerof(@machine_window_open))
    draw_view_toggle(Gui::Strings::Menus::STORAGE_TOGGLE, pointerof(@storage_window_open))
    draw_view_toggle(Gui::Strings::Menus::SPEED_TOGGLE, pointerof(@speed_window_open))
    draw_view_toggle(Gui::Strings::Menus::JOYSTICKS_TOGGLE, pointerof(@joystick_window_open))
    draw_view_toggle(Gui::Strings::Menus::RECORDING_TOGGLE, pointerof(@recording_window_open))
    LibImGui.separator
    if LibImGui.begin_menu(Gui::Strings::Menus::BORDER, true)
      draw_border_mode_item(Gui::Strings::Menus::BORDER_FULL, Config::BorderMode::Full)
      draw_border_mode_item(Gui::Strings::Menus::BORDER_HALF, Config::BorderMode::Half)
      draw_border_mode_item(Gui::Strings::Menus::BORDER_NONE, Config::BorderMode::None)
      LibImGui.end_menu
    end
    if LibImGui.begin_menu(Gui::Strings::Menus::GIGASCREEN, true)
      draw_gigascreen_mode_item(Gui::Strings::Menus::GIGASCREEN_OFF, Config::GigascreenMode::Off)
      draw_gigascreen_mode_item(Gui::Strings::Menus::GIGASCREEN_SLIDING, Config::GigascreenMode::Sliding)
      draw_gigascreen_mode_item(Gui::Strings::Menus::GIGASCREEN_PAIR, Config::GigascreenMode::Pair)
      draw_gigascreen_mode_item(Gui::Strings::Menus::GIGASCREEN_INTERLACE, Config::GigascreenMode::Interlace)
      LibImGui.end_menu
    end
    if LibImGui.menu_item(Gui::Strings::Menus::SPEC256_COLOUR, Pointer(UInt8).null, @spec256_colour, @spec256_available)
      @spec256_colour = !@spec256_colour
    end
    if LibImGui.menu_item(Gui::Strings::Menus::ULAX_COLOUR, Pointer(UInt8).null, @ulax_colour, @ulax_available)
      @ulax_colour = !@ulax_colour
    end
    if LibImGui.menu_item(Gui::Strings::Menus::FULL_DISPLAY, "F5", @full_display, true)
      toggle_full_display
    end
    LibImGui.separator
    @text_size = Gui::UiScale.menu(@text_size)
    LibImGui.end_menu
  end

  private def draw_view_toggle(label : String, flag : Bool*) : Nil
    if LibImGui.menu_item(label, Pointer(UInt8).null, flag.value, true)
      flag.value = !flag.value
    end
  end

  private def draw_border_mode_item(label : String, mode : Config::BorderMode) : Nil
    if LibImGui.menu_item(label, Pointer(UInt8).null, @border_mode == mode, true)
      @border_mode = mode
    end
  end

  private def draw_gigascreen_mode_item(label : String, mode : Config::GigascreenMode) : Nil
    if LibImGui.menu_item(label, Pointer(UInt8).null, @gigascreen_mode == mode, true)
      @gigascreen_mode = mode
    end
  end

  private def draw_help_menu : Nil
    return unless LibImGui.begin_menu(Gui::Strings::Menus::HELP, true)
    if LibImGui.menu_item(Gui::Strings::Menus::HELP, "F1", @help_window_open, true)
      toggle_help_window
    end
    if LibImGui.menu_item(Gui::Strings::Menus::ABOUT, Pointer(UInt8).null, @about_window_open, true)
      @about_window_open = !@about_window_open
    end
    LibImGui.end_menu
  end
end
