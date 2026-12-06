# Speed window: pause/turbo toggles, logarithmic speed slider, preset buttons,
# and audio speed-mode radio buttons.

class Gui::ImGuiPanels
  SPEED_PRESETS      = [50_f32, 100_f32, 200_f32, 400_f32, 800_f32]
  SPEED_BUTTON_MAX_W = 80_f32
  SPEED_BUTTON_MIN_W = 36_f32
  SPEED_BUTTON_GAP   =  4_f32
  SPEED_ROW_MAX_W    = SPEED_PRESETS.size * SPEED_BUTTON_MAX_W + (SPEED_PRESETS.size - 1) * SPEED_BUTTON_GAP

  def draw_speed_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @speed_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::SPEED, pointerof(@speed_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu

      was_paused = @paused
      paused = was_paused
      LibImGui.checkbox(Gui::Strings::Checkboxes::PAUSED, pointerof(paused))
      paused = true if was_paused && !paused && emu.rzx_at_end?
      @paused = paused
      LibImGui.same_line(0, px(16))
      turbo = @turbo
      LibImGui.checkbox(Gui::Strings::Checkboxes::TURBO, pointerof(turbo))
      @turbo = turbo

      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing

      target = @target_speed_pct
      actual_pct = (@speed_multiplier * 100).round.to_i
      mhz = emu.ula.machine_clock_hz.to_f32 * @speed_multiplier / 1_000_000_f32
      ig_text(Gui::Strings::Speed::TARGET_FMT % target.round.to_i)
      ig_text(Gui::Strings::Speed::ACTUAL_FMT % actual_pct)
      ig_text(Gui::Strings::Speed::CPU_MHZ_FMT % mhz)

      LibImGui.spacing
      avail_w = LibImGui.get_content_region_avail.x
      slider_w = Math.min(avail_w, px(SPEED_ROW_MAX_W))
      LibImGui.set_next_item_width(slider_w)
      if LibImGui.slider_float("##speed", pointerof(target),
           Spectrum::Audio::SpeedStrategy::MIN_SPEED_PCT, 1000_f32, Gui::Strings::Speed::SLIDER_PCT_FMT,
           LibImGui::ImGuiSliderFlags_Logarithmic)
        self.target_speed_pct = target
        leave_pause_and_turbo
      end

      LibImGui.spacing
      n = SPEED_PRESETS.size
      total_w = Math.min(avail_w, px(SPEED_ROW_MAX_W))
      raw_btn_w = (total_w - (n - 1) * px(SPEED_BUTTON_GAP)) / n
      btn_w = raw_btn_w.clamp(px(SPEED_BUTTON_MIN_W), px(SPEED_BUTTON_MAX_W))
      preset_size = LibImGui::ImVec2.new(x: btn_w, y: 0_f32)
      SPEED_PRESETS.each_with_index do |preset, i|
        LibImGui.same_line(0, px(SPEED_BUTTON_GAP)) if i > 0
        if LibImGui.button(Gui::Strings::Speed::PRESET_FMT % preset.to_i, preset_size)
          self.target_speed_pct = preset
          leave_pause_and_turbo
        end
      end

      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing

      ig_text(Gui::Strings::Speed::AUDIO_HEADER)
      LibImGui.spacing
      Spectrum::Audio::SpeedMode.each do |mode|
        if LibImGui.radio_button(Gui::Strings::AudioSpeed.label(mode), @audio_speed_mode == mode)
          @audio_speed_mode = mode
        end
        if LibImGui.begin_item_tooltip
          ig_text_wrapped(Gui::Strings::AudioSpeed.tooltip(mode))
          LibImGui.end_tooltip
        end
      end
    end
    LibImGui.end_window
  end
end
