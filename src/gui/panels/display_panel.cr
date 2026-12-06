# Display window: renders the Spectrum composite as an ImGui::Image with
# integer-snap scaling and border modes. Also contains the RZX scrubber.

class Gui::ImGuiPanels
  RZX_SCRUB_STRIP_H    = 32_f32
  RZX_SCRUB_PROGRESS_H =  4_f32

  @rzx_scrub_overlay_hovered : Bool = false

  # ameba:disable Metrics/CyclomaticComplexity
  def draw_display_window(emu : Api::TellyPeppr,
                          composite : UInt32, dockspace_id : UInt32,
                          dims : NamedTuple(width: Int32, height: Int32,
                            border_x: Int32, border_top: Int32, border_bottom: Int32,
                            left_border_lead_t: Int32, visible_window_t: Int32)) : Nil
    mode = @border_mode
    k = picture_scale(dims)
    unit_w, unit_h = case mode
                     in Config::BorderMode::Full then {dims[:width], dims[:height]}
                     in Config::BorderMode::Half then {HALF_W * k, HALF_H * k}
                     in Config::BorderMode::None then {Gui::App::INNER_W * k, Gui::App::INNER_H * k}
                     end

    LibImGui.set_next_window_dock_id(dockspace_id, LibImGui::ImGuiCond_FirstUseEver)

    LibImGui.push_style_var(LibImGui::ImGuiStyleVar_WindowPadding,
      LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))

    flags = LibImGui::ImGuiWindowFlags_NoScrollbar |
            LibImGui::ImGuiWindowFlags_NoScrollWithMouse

    # Live rewind also attaches a player, but it's a transient scrub of the
    # in-progress recording - not RZX playback - so the scrubber stays hidden.
    rzx_active = !emu.rzx_player.nil? && !emu.rewinding?
    scrub_strip_h = (rzx_active && !@full_display) ? px(RZX_SCRUB_STRIP_H) : 0_f32

    if LibImGui.begin_window(Gui::Strings::Windows::DISPLAY, nil, flags)
      draw_fit_context_menu
      avail = LibImGui.get_content_region_avail
      image_avail_y = avail.y - scrub_strip_h
      image_avail_y = 0_f32 if image_avail_y < 0_f32
      sw = avail.x.to_i32 // unit_w
      sh = image_avail_y.to_i32 // unit_h
      scale = sw < sh ? sw : sh
      scale = 1 if scale < 1

      img_w = (unit_w * scale).to_f32
      img_h = (unit_h * scale).to_f32

      fit_if_focused(img_w, img_h + LibImGui.get_frame_height + scrub_strip_h)

      pad_x = ((avail.x - img_w) * 0.5_f32).floor
      pad_y = ((image_avail_y - img_h) * 0.5_f32).floor
      LibImGui.set_cursor_pos_x(LibImGui.get_cursor_pos_x + pad_x) if pad_x > 0
      LibImGui.set_cursor_pos_y(LibImGui.get_cursor_pos_y + pad_y) if pad_y > 0

      uv0, uv1 = display_uv_rect(mode, dims)
      tex_ref = LibImGui::ImTextureRef.new(
        tex_data: Pointer(Void).null,
        tex_id: composite.to_u64)
      LibImGui.image(tex_ref,
        LibImGui::ImVec2.new(x: img_w, y: img_h),
        uv0, uv1)

      if rzx_active
        if @full_display
          draw_rzx_scrubber_overlay(emu, avail)
        else
          draw_rzx_scrubber_strip(emu, avail)
        end
      end
    end
    LibImGui.end_window
    LibImGui.pop_style_var(1)
  end

  private def draw_rzx_scrubber_strip(emu : Api::TellyPeppr, avail : LibImGui::ImVec2) : Nil
    LibImGui.set_cursor_pos_x(px(4))
    LibImGui.set_cursor_pos_y(LibImGui.get_cursor_pos_y + px(2))
    draw_rzx_scrubber_widget(emu, avail.x - px(8))
  end

  private def draw_rzx_scrubber_overlay(emu : Api::TellyPeppr, avail : LibImGui::ImVec2) : Nil
    alpha = @rzx_scrub_overlay_hovered ? 1.0_f32 : 0.18_f32
    LibImGui.push_style_var_float(LibImGui::ImGuiStyleVar_Alpha, alpha)
    LibImGui.set_cursor_pos_x(px(8))
    LibImGui.set_cursor_pos_y(avail.y - px(RZX_SCRUB_STRIP_H) + px(2))
    # Hover state covers the whole widget (slider + button), so pointing at
    # the bar itself - not just the Take Control button - brings it to full
    # opacity, matching the windowed strip's appearance.
    @rzx_scrub_overlay_hovered = draw_rzx_scrubber_widget(emu, avail.x - px(16))
    LibImGui.pop_style_var(1)
  end

  RZX_TAKE_CONTROL_BTN_W = 100_f32
  RZX_TAKE_CONTROL_GAP   =   6_f32

  @rzx_scrub_value : Int32 = 0
  @rzx_scrub_active : Bool = false
  @rzx_scrub_paused_before_drag : Bool = false
  @rzx_scrub_last_seek_value : Int32 = -1

  # Draws the slider + Take Control button. Returns true when any part of the
  # widget is hovered or active, so the full-display overlay can un-dim while
  # the pointer is anywhere on the bar (not only over the button).
  # ameba:disable Metrics/CyclomaticComplexity
  private def draw_rzx_scrubber_widget(emu : Api::TellyPeppr, width : Float32) : Bool
    player = emu.rzx_player
    return false if player.nil?
    total = player.recording.frame_count
    return false if total <= 0

    slider_w = width - px(RZX_TAKE_CONTROL_BTN_W) - px(RZX_TAKE_CONTROL_GAP)
    slider_w = px(32) if slider_w < px(32)

    draw_rzx_buffered_progress(emu, total, slider_w)

    unless @rzx_scrub_active
      if target = emu.rzx_seek_target
        @rzx_scrub_value = target
      else
        @rzx_scrub_value = player.frame_index
      end
    end

    label = format_rzx_scrub_label(emu, @rzx_scrub_value, total)
    LibImGui.set_next_item_width(slider_w)
    LibImGui.slider_int("##rzx_scrub".to_unsafe,
      pointerof(@rzx_scrub_value),
      0, total - 1, label.to_unsafe, LibImGui::ImGuiSliderFlags_NoInput)

    active_now = LibImGui.is_item_active
    hovered = active_now || LibImGui.is_item_hovered(0)
    if active_now && !@rzx_scrub_active
      @rzx_scrub_paused_before_drag = @paused
      @paused = true
      @rzx_scrub_last_seek_value = -1
    elsif active_now && @rzx_scrub_active
      if @rzx_scrub_value != @rzx_scrub_last_seek_value
        begin
          emu.start_rzx_seek(@rzx_scrub_value)
          @rzx_scrub_last_seek_value = @rzx_scrub_value
        rescue ArgumentError
        end
      end
    elsif !active_now && @rzx_scrub_active
      if @rzx_scrub_value != @rzx_scrub_last_seek_value
        begin
          emu.start_rzx_seek(@rzx_scrub_value)
        rescue ArgumentError
        end
      end
      @rzx_scrub_last_seek_value = -1
      @paused = @rzx_scrub_paused_before_drag
    end
    @rzx_scrub_active = active_now

    LibImGui.same_line(0, px(RZX_TAKE_CONTROL_GAP))
    btn_size = LibImGui::ImVec2.new(x: px(RZX_TAKE_CONTROL_BTN_W), y: 0_f32)
    if LibImGui.button(Gui::Strings::Buttons::RZX_TAKE_CONTROL, btn_size)
      emu.take_rzx_control(branch: @record_on_take_control)
      @paused = false
    end
    hovered || LibImGui.is_item_active || LibImGui.is_item_hovered(0)
  end

  private def format_rzx_scrub_label(emu : Api::TellyPeppr, current : Int32, total : Int32) : String
    cur_s = frame_to_seconds(emu, current)
    tot_s = frame_to_seconds(emu, total)
    cm, cs = cur_s.divmod(60)
    tm, ts = tot_s.divmod(60)
    "Frame %d / %d (%02d:%02d / %02d:%02d)" % {current, total, cm, cs, tm, ts}
  end

  private def frame_to_seconds(emu : Api::TellyPeppr, frame : Int32) : Int32
    fps = case emu.model
          when "48k"      then 50_f64
          when "pentagon" then 48.829_f64
          else                 50.08_f64
          end
    (frame / fps).to_i32
  end

  private def draw_rzx_buffered_progress(emu : Api::TellyPeppr, total : Int32, width : Float32) : Nil
    size = LibImGui::ImVec2.new(x: width, y: px(RZX_SCRUB_PROGRESS_H))
    buffer = emu.rzx_rewind
    last = buffer.try(&.snapshots.last?)
    if last && total > 1
      fraction = last.frame_index.to_f32 / (total - 1).to_f32
      LibImGui.progress_bar(fraction, size, Pointer(UInt8).null)
    else
      LibImGui.dummy(size)
    end
  end

  # How many picture pixels one Spectrum pixel takes: 1, or 2 on the ZX-Poly,
  # whose 640x480 picture scans the paper as 512x384.
  private def picture_scale(dims : NamedTuple(width: Int32, height: Int32,
                              border_x: Int32, border_top: Int32, border_bottom: Int32,
                              left_border_lead_t: Int32, visible_window_t: Int32)) : Int32
    {(dims[:width] - 2 * dims[:border_x]) // Gui::App::INNER_W, 1}.max
  end

  private def display_uv_rect(mode : Config::BorderMode,
                              dims : NamedTuple(width: Int32, height: Int32,
                                border_x: Int32, border_top: Int32, border_bottom: Int32,
                                left_border_lead_t: Int32,
                                visible_window_t: Int32)) : Tuple(LibImGui::ImVec2, LibImGui::ImVec2)
    case mode
    in Config::BorderMode::Full
      {LibImGui::ImVec2.new(x: 0_f32, y: 1_f32),
       LibImGui::ImVec2.new(x: 1_f32, y: 0_f32)}
    in Config::BorderMode::Half
      k = picture_scale(dims)
      sw = dims[:width].to_f32
      sh = dims[:height].to_f32
      bx = (dims[:border_x] - HALF_BORDER_X * k).to_f32
      by = (dims[:border_top] - HALF_BORDER_Y * k).to_f32
      w = (HALF_W * k).to_f32
      h = (HALF_H * k).to_f32
      {LibImGui::ImVec2.new(x: bx / sw, y: (sh - by) / sh),
       LibImGui::ImVec2.new(x: (bx + w) / sw, y: (sh - by - h) / sh)}
    in Config::BorderMode::None
      sw = dims[:width].to_f32
      sh = dims[:height].to_f32
      k = picture_scale(dims)
      bx = dims[:border_x].to_f32
      by = dims[:border_top].to_f32
      iw = (Gui::App::INNER_W * k).to_f32
      ih = (Gui::App::INNER_H * k).to_f32
      {LibImGui::ImVec2.new(x: bx / sw, y: (sh - by) / sh),
       LibImGui::ImVec2.new(x: (bx + iw) / sw, y: (sh - by - ih) / sh)}
    end
  end
end
