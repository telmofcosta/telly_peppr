# File browser window (load + save modes), overwrite confirmation popup.

class Gui::ImGuiPanels
  def draw_browser_window : Nil
    return unless @browser_open
    default_size = LibImGui::ImVec2.new(x: px(460), y: px(480))
    LibImGui.set_next_window_size(default_size, LibImGui::ImGuiCond_FirstUseEver)

    if browser_dir != @browser_thumb_cache_dir
      clear_browser_thumb_cache
      @browser_thumb_cache_dir = browser_dir
    end

    # Re-established each frame while the selected file row is rendered.
    @browser_sel_anchor_valid = false
    @browser_preview_path = nil

    @browser_list.searchable = @browser_mode == :load
    @browser_list.on_selected_row = ->(entry : Gui::FileListing::Entry) {
      capture_browser_preview_anchor(entry[1], entry[2])
    }
    if LibImGui.begin_window(browser_window_title, pointerof(@browser_open), 0)
      @browser_list.draw do
        draw_browser_save_controls if @browser_mode == :save
      end
    end
    LibImGui.end_window
    handle_browser_pick

    # Drawn after the browser window so it floats on top, anchored to the
    # selected row rather than the mouse.
    update_browser_preview_side
    draw_browser_preview_popup
    draw_overwrite_confirm_popup
  end

  # A file picked in the list: a save browser puts its name in the filename box, a load browser
  # asks for it to be loaded and closes.
  private def handle_browser_pick : Nil
    return unless path = @browser_list.take_picked
    if @browser_mode == :save
      set_browser_filename(File.basename(path))
    else
      @browser_load_request = path
      @browser_open = false
    end
  end

  # Tracks the direction the selection last moved so the preview can sit out of
  # the way: moving down the list prefers the preview above the row, moving up
  # prefers below. Unchanged selection keeps the last preference.
  private def update_browser_preview_side : Nil
    selected = @browser_list.selected_index
    if selected != @browser_prev_selected_index
      @browser_preview_above = selected > @browser_prev_selected_index
      @browser_prev_selected_index = selected
    end
  end

  # Records the selected row's screen rect and (for files) its path, consumed
  # later by draw_browser_preview_popup to place the thumbnail strip.
  private def capture_browser_preview_anchor(path : String, kind : Symbol) : Nil
    mn = LibImGui.get_item_rect_min
    mx = LibImGui.get_item_rect_max
    @browser_sel_right = @browser_list.right_edge
    @browser_sel_top = mn.y
    @browser_sel_bottom = mx.y
    @browser_sel_anchor_valid = true
    @browser_preview_path = kind == :file ? path : nil
  end

  # Native SCREEN$ size for strip thumbnails, the gap between them, and the
  # maximum width of the floating preview (it scrolls horizontally past this).
  PREVIEW_THUMB_W    = 256_f32
  PREVIEW_THUMB_H    = 192_f32
  PREVIEW_GAP        =   6_f32
  PREVIEW_MAX_W      = 540_f32
  PREVIEW_ANCHOR_GAP =   2_f32

  # ImGui default style metrics we size the window against so padding stays
  # symmetric: WindowPadding (8 on each side) and ScrollbarSize (the horizontal
  # scrollbar's thickness, only reserved when the strip overflows). They scale
  # with the interface (`px`); the thumbnails keep their native size.
  PREVIEW_WIN_PAD     =  8_f32
  PREVIEW_SCROLLBAR_H = 14_f32

  # Floating, mouse-independent preview anchored under (or over) the selected
  # file row: a single horizontally-scrollable strip of its SCREEN$ thumbnails.
  # Because it's a real window (not a tooltip) the user can move into it and
  # scroll. Skipped when the selection isn't a tape with thumbnails.
  private def draw_browser_preview_popup : Nil
    return unless @browser_sel_anchor_valid
    path = @browser_preview_path
    return if path.nil?
    textures = browser_thumbnails_for(path)
    return if textures.nil?

    # Width to show the whole strip; cap it and add a scrollbar only when the
    # strip actually overflows, so the extra height isn't slack at the bottom.
    strip_w = textures.size * PREVIEW_THUMB_W + (textures.size - 1) * PREVIEW_GAP
    full_w = strip_w + 2 * px(PREVIEW_WIN_PAD)
    needs_scroll = full_w > PREVIEW_MAX_W
    preview_w = needs_scroll ? PREVIEW_MAX_W : full_w
    preview_h = PREVIEW_THUMB_H + 2 * px(PREVIEW_WIN_PAD) + (needs_scroll ? px(PREVIEW_SCROLLBAR_H) : 0_f32)

    pos = browser_preview_pos(preview_w, preview_h)
    LibImGui.set_next_window_pos(pos, LibImGui::ImGuiCond_Always,
      LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
    LibImGui.set_next_window_size(
      LibImGui::ImVec2.new(x: preview_w, y: preview_h), LibImGui::ImGuiCond_Always)

    flags = LibImGui::ImGuiWindowFlags_NoTitleBar | LibImGui::ImGuiWindowFlags_NoResize |
            LibImGui::ImGuiWindowFlags_NoMove | LibImGui::ImGuiWindowFlags_NoCollapse |
            LibImGui::ImGuiWindowFlags_NoSavedSettings | LibImGui::ImGuiWindowFlags_NoFocusOnAppearing |
            LibImGui::ImGuiWindowFlags_NoDocking | LibImGui::ImGuiWindowFlags_HorizontalScrollbar
    if LibImGui.begin_window("##browser_preview", Pointer(Bool).null, flags)
      draw_browser_thumbnail_strip(textures)
    end
    LibImGui.end_window
  end

  # Positions the preview beside the selected row (to its right, so the file
  # name stays visible) and above or below it per the navigation direction,
  # falling back to the opposite side when the preferred one doesn't fit.
  # Clamped to the viewport work area.
  private def browser_preview_pos(preview_w : Float32, preview_h : Float32) : LibImGui::ImVec2
    vp = LibImGui.get_main_viewport.as(LibImGui::ImGuiViewport*).value
    left = vp.work_pos.x
    right = vp.work_pos.x + vp.work_size.x
    top = vp.work_pos.y
    bottom = vp.work_pos.y + vp.work_size.y

    x = @browser_sel_right + PREVIEW_ANCHOR_GAP
    x = right - preview_w if x + preview_w > right
    x = left if x < left

    above_y = @browser_sel_top - PREVIEW_ANCHOR_GAP - preview_h
    below_y = @browser_sel_bottom + PREVIEW_ANCHOR_GAP
    fits_above = above_y >= top
    fits_below = below_y + preview_h <= bottom

    y = if @browser_preview_above
          fits_above ? above_y : (fits_below ? below_y : above_y)
        else
          fits_below ? below_y : (fits_above ? above_y : below_y)
        end
    LibImGui::ImVec2.new(x: x, y: y)
  end

  # One horizontal row of native-size SCREEN$ thumbnails. The enclosing window
  # has a horizontal scrollbar so longer strips scroll left/right.
  private def draw_browser_thumbnail_strip(textures : Array(UInt32)) : Nil
    size = LibImGui::ImVec2.new(x: PREVIEW_THUMB_W, y: PREVIEW_THUMB_H)
    uv0 = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
    uv1 = LibImGui::ImVec2.new(x: 1_f32, y: 1_f32)
    textures.each_with_index do |tex_id, i|
      LibImGui.same_line(0, PREVIEW_GAP) if i > 0
      tex_ref = LibImGui::ImTextureRef.new(tex_data: Pointer(Void).null, tex_id: tex_id.to_u64)
      LibImGui.image(tex_ref, size, uv0, uv1)
    end
  end

  private def draw_browser_save_controls : Nil
    LibImGui.set_next_item_width(-px(90))
    flags = LibImGui::ImGuiInputTextFlags_EnterReturnsTrue
    submitted = LibImGui.input_text("##save_filename",
      @browser_save_filename_buf.to_unsafe,
      LibC::SizeT.new(@browser_save_filename_buf.size),
      flags, Pointer(Void).null, Pointer(Void).null)

    unless @browser_save_kind == :recording
      LibImGui.same_line(0, px(8))
      LibImGui.set_next_item_width(px(74))
      items = SAVE_FORMATS.map { |(_, _, label)| label }.join('\u{0}') + "\u{0}"
      if LibImGui.combo("##save_format", pointerof(@save_format_index), items, -1)
        rewrite_save_extension
      end
    end

    LibImGui.spacing
    save_btn = LibImGui.button(Gui::Strings::Buttons::SAVE, LibImGui::ImVec2.new(x: px(70), y: 0_f32))
    LibImGui.same_line(0, px(4))
    if LibImGui.button(Gui::Strings::Buttons::CANCEL, LibImGui::ImVec2.new(x: px(70), y: 0_f32))
      @browser_open = false
    end
    LibImGui.separator

    request_save_path if submitted || save_btn
  end

  private def browser_window_title : String
    return Gui::Strings::Windows::OPEN_FILE unless @browser_mode == :save
    @browser_save_kind == :recording ? Gui::Strings::Windows::SAVE_RECORDING : Gui::Strings::Windows::SAVE_STATE
  end

  private def request_save_path : Nil
    name = browser_filename.strip
    return if name.empty?
    ext = current_save_ext
    name += ext unless name.downcase.ends_with?(ext)
    full = File.join(browser_dir, name)
    if File.exists?(full)
      @browser_overwrite_pending = true
      @browser_overwrite_open_request = true
    else
      emit_save_request(full)
    end
  end

  # Route a confirmed save path to the right request channel: recording
  # saves go to the recording pipeline, everything else to state-save.
  private def emit_save_request(full : String) : Nil
    if @browser_save_kind == :recording
      @recording_save_request = full
    else
      @browser_save_request = full
    end
    @browser_open = false
  end

  private def rewrite_save_extension : Nil
    name = browser_filename.strip
    return if name.empty?
    lower = name.downcase
    SAVE_FORMATS.each do |(_, ext, _)|
      if lower.ends_with?(ext)
        name = name[0, name.size - ext.size]
        break
      end
    end
    set_browser_filename(name + current_save_ext)
  end

  RECORDING_SAVE_EXT = ".rzx"

  private def current_save_ext : String
    return RECORDING_SAVE_EXT if @browser_save_kind == :recording
    SAVE_FORMATS[@save_format_index][1]
  end

  private def draw_overwrite_confirm_popup : Nil
    return unless @browser_overwrite_pending
    # ImGui builds a popup's ID from the window that is current, so it has to be opened here, where
    # begin_popup_modal asks for it, and not from inside the browser window.
    if @browser_overwrite_open_request
      LibImGui.open_popup("##confirm_overwrite", 0)
      @browser_overwrite_open_request = false
    end
    flags = LibImGui::ImGuiWindowFlags_AlwaysAutoResize |
            LibImGui::ImGuiWindowFlags_NoDocking
    if LibImGui.begin_popup_modal("##confirm_overwrite", Pointer(Bool).null, flags)
      if LibImGui.is_key_pressed(LibImGui::ImGuiKey_Escape, false)
        @browser_overwrite_pending = false
        LibImGui.close_current_popup
      end
      ig_text(Gui::Strings::Modals::FILE_EXISTS_OVERWRITE)
      ig_text(File.join(browser_dir, resolved_save_filename))
      LibImGui.spacing

      if LibImGui.button(Gui::Strings::Buttons::OVERWRITE, LibImGui::ImVec2.new(x: px(100), y: 0_f32))
        emit_save_request(File.join(browser_dir, resolved_save_filename))
        @browser_overwrite_pending = false
        LibImGui.close_current_popup
      end
      LibImGui.same_line(0, px(8))
      if LibImGui.button(Gui::Strings::Buttons::CANCEL, LibImGui::ImVec2.new(x: px(80), y: 0_f32))
        @browser_overwrite_pending = false
        LibImGui.close_current_popup
      end
      LibImGui.end_popup
    end
  end

  private def resolved_save_filename : String
    name = browser_filename.strip
    ext = current_save_ext
    name.downcase.ends_with?(ext) ? name : "#{name}#{ext}"
  end
end
