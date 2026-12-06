# Status-bar UI: bottom-edge strip with clock, flash messages, and toggle icons.
# Also includes the toggle-style helpers shared by the status-bar icon buttons.

class Gui::ImGuiPanels
  STATUS_FLASH_COLOR = LibImGui::ImVec4.new(x: 0.50_f32, y: 0.85_f32, z: 0.55_f32, w: 1_f32)
  ICON_FONT_SIZE     = 32_f32

  # Recording toggle is a "[dot REC]" pill: the record dot at REC_DOT_SIZE
  # followed by the word REC at REC_WORD_SIZE (both smaller than the 32px
  # icon toggles, to keep the pill narrow). REC lives here (not in
  # strings.cr) - it's part of the icon, not UI copy.
  REC_PILL_PAD  = 12_f32
  REC_PILL_GAP  =  6_f32
  REC_DOT_SIZE  = 24_f32
  REC_WORD_SIZE = 12_f32
  REC_WORD      = "REC"

  def draw_status_bar(emu : Api::TellyPeppr, viewport : Pointer(Void), bar_h : Float32) : Nil
    LibImGui.push_style_var(LibImGui::ImGuiStyleVar_WindowPadding,
      LibImGui::ImVec2.new(x: px(8), y: 0_f32))

    flags = LibImGui::ImGuiWindowFlags_NoDocking |
            LibImGui::ImGuiWindowFlags_NoTitleBar |
            LibImGui::ImGuiWindowFlags_NoCollapse
    opened = LibImGui.begin_viewport_side_bar("##statusbar".to_unsafe, viewport,
      LibImGui::ImGuiDir_Down, bar_h, flags)
    if opened
      bar_w = LibImGui.get_content_region_avail.x
      arch = Gui::Strings::Machine.display_name(emu.model)
      mhz = emu.ula.machine_clock_hz.to_f32 * @speed_multiplier / 1_000_000_f32
      LibImGui.set_cursor_pos_y((bar_h - LibImGui.get_font_size) / 2)
      clock_fmt = if emu.ulax
                    Gui::Strings::Status::CLOCK_ULAX_FMT
                  elsif emu.spec256
                    Gui::Strings::Status::CLOCK_SPEC256_FMT
                  else
                    Gui::Strings::Status::CLOCK_FMT
                  end
      ig_text(clock_fmt % {arch, mhz})
      draw_status_flash(bar_h)
      draw_window_toggles(emu, bar_h, bar_w)
    end
    LibImGui.end_window
    LibImGui.pop_style_var(1)
  end

  private def draw_status_flash(bar_h : Float32) : Nil
    flash = @status_flash
    return if flash.nil?
    text, posted_at = flash
    if Time.instant - posted_at > STATUS_FLASH_DURATION
      @status_flash = nil
      return
    end
    LibImGui.same_line(0, px(24))
    LibImGui.set_cursor_pos_y((bar_h - LibImGui.get_font_size) / 2)
    LibImGui.text_colored(STATUS_FLASH_COLOR, text.to_unsafe)
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def draw_window_toggles(emu : Api::TellyPeppr, status_h : Float32, status_w : Float32) : Nil
    panel_icons = [
      Gui::Strings::Icons::SETTINGS,
      Gui::Strings::Icons::MACHINE,
      Gui::Strings::Icons::SPEED,
      Gui::Strings::Icons::JOYSTICK,
      Gui::Strings::Icons::STORAGE,
      Gui::Strings::Icons::RECORDING,
      Gui::Strings::Icons::HELP,
    ]
    # Measure the icon glyphs (ICON_FONT_SIZE) and the recording pill's two
    # parts (dot at REC_DOT_SIZE, REC at REC_WORD_SIZE) under their own fonts.
    LibImGui.push_font(Pointer(Void).null, ICON_FONT_SIZE)
    all_icons = [Gui::Strings::Icons::MONITOR] + panel_icons
    glyph_w = all_icons.max_of { |icon| LibImGui.calc_text_size(icon, Pointer(UInt8).null, false, -1_f32).x }
    LibImGui.pop_font
    LibImGui.push_font(Pointer(Void).null, REC_DOT_SIZE)
    rec_dot_w = LibImGui.calc_text_size(Gui::Strings::Icons::RECORDING, Pointer(UInt8).null, false, -1_f32).x
    LibImGui.pop_font
    LibImGui.push_font(Pointer(Void).null, REC_WORD_SIZE)
    rec_word_w = LibImGui.calc_text_size(REC_WORD, Pointer(UInt8).null, false, -1_f32).x
    LibImGui.pop_font

    button_w = glyph_w + px(28)
    rec_pill_w = px(REC_PILL_PAD) * 2 + rec_dot_w + px(REC_PILL_GAP) + rec_word_w
    spacing = px(4)
    monitor_gap = px(16)
    margin = px(16)
    # All panel icons are button_w wide except the recording pill (rec_pill_w),
    # with a uniform gap between each.
    panel_total_w = button_w * (panel_icons.size - 1) + rec_pill_w + spacing * (panel_icons.size - 1)
    total_w = button_w + monitor_gap + panel_total_w + margin
    button_h = px(ICON_FONT_SIZE + 6)
    icon_y = (status_h - button_h) / 2
    first_x = status_w - total_w
    panel_first_x = first_x + button_w + monitor_gap
    btn_size = LibImGui::ImVec2.new(x: button_w, y: 0_f32)

    LibImGui.push_font(Pointer(Void).null, ICON_FONT_SIZE)
    # Monitor icon: enters full-display-window mode.
    push_toggle_style(default_color)
    LibImGui.set_cursor_pos_x(first_x)
    LibImGui.set_cursor_pos_y(icon_y)
    toggle_full_display if LibImGui.button(Gui::Strings::Icons::MONITOR, btn_size)
    icon_tooltip(Gui::Strings::Icons::MONITOR)
    pop_toggle_style

    # Running x: most toggles are button_w wide; the recording pill is wider,
    # so each branch advances x by its own width.
    x = panel_first_x
    panel_icons.each do |icon|
      if icon == Gui::Strings::Icons::STORAGE
        draw_storage_status_icon(emu, x, icon_y, btn_size)
        x += button_w + spacing
      elsif icon == Gui::Strings::Icons::RECORDING
        draw_recording_status_icon(emu, x, icon_y, rec_dot_w, rec_pill_w)
        x += rec_pill_w + spacing
      else
        push_toggle_style(default_color)
        LibImGui.set_cursor_pos_x(x)
        LibImGui.set_cursor_pos_y(icon_y)
        with_active_border(window_open?(icon)) do
          case icon
          when Gui::Strings::Icons::HELP     then toggle_help_window if LibImGui.button(icon, btn_size)
          when Gui::Strings::Icons::SETTINGS then toggle_settings_window if LibImGui.button(icon, btn_size)
          when Gui::Strings::Icons::MACHINE  then toggle_machine_window if LibImGui.button(icon, btn_size)
          when Gui::Strings::Icons::SPEED    then toggle_speed_window if LibImGui.button(icon, btn_size)
          when Gui::Strings::Icons::JOYSTICK then toggle_joystick_window if LibImGui.button(icon, btn_size)
          end
          icon_tooltip(icon)
        end
        pop_toggle_style
        x += button_w + spacing
      end
    end
    LibImGui.pop_font
  end

  private def draw_storage_status_icon(emu : Api::TellyPeppr, x : Float32, y : Float32,
                                       btn_size : LibImGui::ImVec2) : Nil
    tape = emu.tape
    state = emu.fdc_state
    has_tape = !tape.nil?
    has_disk = !emu.disk.nil?
    playing = tape.try(&.playing?) || false
    motor_on = state.try(&.[:motor]) || false
    push_toggle_style(storage_color(has_tape || has_disk, playing || motor_on))
    LibImGui.set_cursor_pos_x(x)
    LibImGui.set_cursor_pos_y(y)
    with_active_border(@storage_window_open) do
      toggle_storage_window if LibImGui.button(Gui::Strings::Icons::STORAGE, btn_size)
      icon_tooltip(Gui::Strings::Icons::STORAGE)
    end
    pop_toggle_style
  end

  # Recording toggle: a "[dot REC]" pill. A transparent full-size button
  # provides the click target, hover/active background, and active border
  # (matching the icon toggles); the dot and word are drawn on top at their
  # own font sizes. Only the dot changes color - red while recording, white
  # otherwise (idle or RZX playback).
  private def draw_recording_status_icon(emu : Api::TellyPeppr, rec_x : Float32, icon_y : Float32,
                                         dot_w : Float32, pill_w : Float32) : Nil
    dot_color = emu.recording? ? REC_DOT_COLOR : default_color
    push_toggle_style(default_color)
    LibImGui.set_cursor_pos_x(rec_x)
    LibImGui.set_cursor_pos_y(icon_y)
    clicked = false
    button_h = 0_f32
    with_active_border(@recording_window_open) do
      clicked = LibImGui.button("##recording", LibImGui::ImVec2.new(x: pill_w, y: 0_f32))
      button_h = LibImGui.get_item_rect_max.y - LibImGui.get_item_rect_min.y
      icon_tooltip(Gui::Strings::Icons::RECORDING)
    end

    # Dot overlay (REC_DOT_SIZE), vertically centered on the button.
    LibImGui.push_font(Pointer(Void).null, REC_DOT_SIZE)
    LibImGui.set_cursor_pos_x(rec_x + px(REC_PILL_PAD))
    LibImGui.set_cursor_pos_y(icon_y + (button_h - px(REC_DOT_SIZE)) / 2)
    LibImGui.text_colored(dot_color, Gui::Strings::Icons::RECORDING.to_unsafe)
    LibImGui.pop_font

    # REC overlay (REC_WORD_SIZE), vertically centered on the button.
    LibImGui.push_font(Pointer(Void).null, REC_WORD_SIZE)
    LibImGui.set_cursor_pos_x(rec_x + px(REC_PILL_PAD) + dot_w + px(REC_PILL_GAP))
    LibImGui.set_cursor_pos_y(icon_y + (button_h - px(REC_WORD_SIZE)) / 2)
    LibImGui.text_colored(default_color, REC_WORD.to_unsafe)
    LibImGui.pop_font

    pop_toggle_style
    toggle_recording_window if clicked
  end

  ICON_TOOLTIPS = {
    Gui::Strings::Icons::MONITOR   => Gui::Strings::IconTooltips::MONITOR,
    Gui::Strings::Icons::HELP      => Gui::Strings::IconTooltips::HELP,
    Gui::Strings::Icons::SETTINGS  => Gui::Strings::IconTooltips::SETTINGS,
    Gui::Strings::Icons::MACHINE   => Gui::Strings::IconTooltips::MACHINE,
    Gui::Strings::Icons::SPEED     => Gui::Strings::IconTooltips::SPEED,
    Gui::Strings::Icons::JOYSTICK  => Gui::Strings::IconTooltips::JOYSTICK,
    Gui::Strings::Icons::STORAGE   => Gui::Strings::IconTooltips::STORAGE,
    Gui::Strings::Icons::RECORDING => Gui::Strings::IconTooltips::RECORDING,
  }

  private def icon_tooltip(icon : String) : Nil
    label = ICON_TOOLTIPS[icon]?
    return if label.nil?
    LibImGui.push_font(Pointer(Void).null, Gui::App::FONT_SIZE)
    if LibImGui.begin_item_tooltip
      ig_text(label)
      LibImGui.end_tooltip
    end
    LibImGui.pop_font
  end

  ACTIVE_BORDER_COLOR = LibImGui::ImVec4.new(x: 0.30_f32, y: 0.65_f32, z: 1.00_f32, w: 1_f32)
  ACTIVE_BORDER_PX    = 2_f32

  private def with_active_border(active : Bool, &)
    if active
      LibImGui.push_style_var_float(LibImGui::ImGuiStyleVar_FrameBorderSize, px(ACTIVE_BORDER_PX))
      LibImGui.push_style_color(LibImGui::ImGuiCol_Border, ACTIVE_BORDER_COLOR)
    end
    yield
    if active
      LibImGui.pop_style_color(1)
      LibImGui.pop_style_var(1)
    end
  end

  private def window_open?(icon : String) : Bool
    case icon
    when Gui::Strings::Icons::HELP     then @help_window_open
    when Gui::Strings::Icons::SETTINGS then @settings_window_open
    when Gui::Strings::Icons::MACHINE  then @machine_window_open
    when Gui::Strings::Icons::STORAGE  then @storage_window_open
    when Gui::Strings::Icons::SPEED    then @speed_window_open
    when Gui::Strings::Icons::JOYSTICK then @joystick_window_open
    else                                    false
    end
  end

  TOGGLE_TEXT_ALIGN = LibImGui::ImVec2.new(x: 0.4_f32, y: 0.5_f32)

  private def push_toggle_style(text_color : LibImGui::ImVec4) : Nil
    transparent = LibImGui::ImVec4.new(x: 0_f32, y: 0_f32, z: 0_f32, w: 0_f32)
    hover_bg = LibImGui::ImVec4.new(x: 1_f32, y: 1_f32, z: 1_f32, w: 0.10_f32)
    active_bg = LibImGui::ImVec4.new(x: 1_f32, y: 1_f32, z: 1_f32, w: 0.20_f32)
    LibImGui.push_style_color(LibImGui::ImGuiCol_Button, transparent)
    LibImGui.push_style_color(LibImGui::ImGuiCol_ButtonHovered, hover_bg)
    LibImGui.push_style_color(LibImGui::ImGuiCol_ButtonActive, active_bg)
    LibImGui.push_style_color(LibImGui::ImGuiCol_Text, text_color)
    LibImGui.push_style_var(LibImGui::ImGuiStyleVar_ButtonTextAlign, TOGGLE_TEXT_ALIGN)
  end

  private def pop_toggle_style : Nil
    LibImGui.pop_style_var(1)
    LibImGui.pop_style_color(4)
  end

  private def default_color : LibImGui::ImVec4
    LibImGui::ImVec4.new(x: 1_f32, y: 1_f32, z: 1_f32, w: 1_f32)
  end

  private def storage_color(has_media : Bool, active : Bool) : LibImGui::ImVec4
    if !has_media
      LibImGui::ImVec4.new(x: 0.45_f32, y: 0.45_f32, z: 0.45_f32, w: 1_f32)
    elsif active
      LibImGui::ImVec4.new(x: 0.40_f32, y: 0.85_f32, z: 0.40_f32, w: 1_f32)
    else
      default_color
    end
  end

  private def tape_row_color(category : Spectrum::Tape::Event::Category) : LibImGui::ImVec4?
    case category
    in .data?   then nil
    in .turbo?  then TAPE_TURBO_COLOR
    in .timing? then TAPE_TIMING_COLOR
    in .flow?   then TAPE_FLOW_COLOR
    in .meta?   then TAPE_META_COLOR
    end
  end

  private def push_text_color(col : LibImGui::ImVec4) : Nil
    LibImGui.push_style_color(LibImGui::ImGuiCol_Text, col)
  end
end
