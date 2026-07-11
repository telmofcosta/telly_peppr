# File browser window (load + save modes), overwrite confirmation popup.

class Gui::ImGuiPanels
  def draw_browser_window : Nil
    return unless @browser_open
    default_size = LibImGui::ImVec2.new(x: 460_f32, y: 480_f32)
    LibImGui.set_next_window_size(default_size, LibImGui::ImGuiCond_FirstUseEver)

    if @browser_dir != @browser_thumb_cache_dir
      clear_browser_thumb_cache
      @browser_thumb_cache_dir = @browser_dir
    end

    # Re-established each frame while the selected file row is rendered.
    @browser_sel_anchor_valid = false
    @browser_preview_path = nil

    if LibImGui.begin_window(browser_window_title, pointerof(@browser_open), 0)
      ig_text(@browser_dir)
      LibImGui.separator

      draw_browser_save_controls if @browser_mode == :save

      entries = browser_nav_entries(@browser_dir)
      submitted = false
      if @browser_mode == :load
        submitted = draw_browser_search
        entries = apply_browser_search(entries)
      end
      @browser_selected_index = @browser_selected_index.clamp(0, {entries.size - 1, 0}.max)
      handle_browser_keyboard(entries)
      if submitted && (entry = entries[@browser_selected_index]?)
        activate_browser_entry(entry)
      end
      draw_browser_list(entries)
      if entries.empty? && !browser_search_query.empty?
        LibImGui.text_colored(HINT_TEXT_GRAY, Gui::Strings::Browser::NO_MATCHES.to_unsafe)
      end
    end
    LibImGui.end_window

    # Drawn after the browser window so it floats on top, anchored to the
    # selected row rather than the mouse.
    update_browser_preview_side
    draw_browser_preview_popup
    draw_overwrite_confirm_popup
  end

  # Tracks the direction the selection last moved so the preview can sit out of
  # the way: moving down the list prefers the preview above the row, moving up
  # prefers below. Unchanged selection keeps the last preference.
  private def update_browser_preview_side : Nil
    if @browser_selected_index != @browser_prev_selected_index
      @browser_preview_above = @browser_selected_index > @browser_prev_selected_index
      @browser_prev_selected_index = @browser_selected_index
    end
  end

  # Ordered list shown in the browser: the parent ".." entry (unless at the
  # filesystem root), then directories and files from list_browser_dir. Each
  # entry is {display_name, full_path, kind} with kind in :parent/:dir/:file.
  private def browser_nav_entries(dir : String) : Array({String, String, Symbol})
    entries = [] of {String, String, Symbol}
    parent = File.dirname(dir)
    entries << {Gui::Strings::Browser::PARENT_DIR, parent, :parent} unless parent == dir
    list_browser_dir(dir).each do |(name, is_dir)|
      entries << {name, File.join(dir, name), is_dir ? :dir : :file}
    end
    entries
  end

  # Draws the fuzzy-search box. Focused on the frame after the browser opens.
  # Returns true when the user pressed Enter (to activate the top/selected
  # result). Single-line input ignores Up/Down, leaving them for list nav.
  private def draw_browser_search : Bool
    if @browser_focus_search
      LibImGui.set_keyboard_focus_here(0)
      @browser_focus_search = false
    end
    LibImGui.set_next_item_width(-1_f32)
    submitted = LibImGui.input_text_with_hint("##browser_search",
      Gui::Strings::Browser::SEARCH_HINT, @browser_search_buf.to_unsafe,
      LibC::SizeT.new(@browser_search_buf.size),
      LibImGui::ImGuiInputTextFlags_EnterReturnsTrue, Pointer(Void).null, Pointer(Void).null)
    LibImGui.separator
    submitted
  end

  # Filters + ranks entries by the current query. Snaps the selection back to
  # the best match whenever the query changes. Empty query => list unchanged.
  private def apply_browser_search(entries : Array({String, String, Symbol})) : Array({String, String, Symbol})
    query = browser_search_query
    if query != @browser_last_query
      @browser_last_query = query
      @browser_selected_index = 0
    end
    return entries if query.empty?

    scored = [] of {Int32, {String, String, Symbol}}
    entries.each do |entry|
      next if entry[2] == :parent # ".." is meaningless in search results
      if s = Gui::FuzzyMatch.score(query, entry[0])
        scored << {s, entry}
      end
    end
    # Highest score first (negated key), ties broken alphabetically.
    scored.sort_by! { |(match_score, entry)| {-match_score, entry[0].downcase} }
    scored.map { |(_, entry)| entry }
  end

  # Renders the selectable file list. Single click selects an entry; double
  # click activates it. A pending keyboard move scrolls the list to the
  # selection so arrow navigation stays visible. For the selected row we also
  # capture its screen rect + path so the floating preview can anchor to it.
  private def draw_browser_list(entries : Array({String, String, Symbol})) : Nil
    entries.each_with_index do |(name, path, kind), i|
      icon = kind == :file ? Gui::Strings::Icons::BROWSER_FILE : Gui::Strings::Icons::BROWSER_FOLDER
      selected = i == @browser_selected_index
      if LibImGui.selectable("#{icon}  #{name}", selected,
           LibImGui::ImGuiSelectableFlags_AllowDoubleClick,
           LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
        @browser_selected_index = i
        activate_browser_entry(entries[i]) if LibImGui.is_mouse_double_clicked(LibImGui::ImGuiMouseButton_Left)
      end
      if selected
        LibImGui.set_scroll_here_y(0.5_f32) if @browser_scroll_to_selected
        capture_browser_preview_anchor(path, kind)
      end
    end
    @browser_scroll_to_selected = false
  end

  # Records the selected row's screen rect and (for files) its path, consumed
  # later by draw_browser_preview_popup to place the thumbnail strip.
  private def capture_browser_preview_anchor(path : String, kind : Symbol) : Nil
    mn = LibImGui.get_item_rect_min
    mx = LibImGui.get_item_rect_max
    @browser_sel_right = mx.x
    @browser_sel_top = mn.y
    @browser_sel_bottom = mx.y
    @browser_sel_anchor_valid = true
    @browser_preview_path = kind == :file ? path : nil
  end

  # Activates an entry: navigate for directories / parent, load (or fill the
  # save filename) for files.
  private def activate_browser_entry(entry : {String, String, Symbol}) : Nil
    _name, path, kind = entry
    case kind
    when :parent, :dir
      @browser_dir = path
      @browser_selected_index = 0
      # Reset the filter for the new directory and return focus to the box.
      clear_browser_search
      @browser_focus_search = true
    when :file
      if @browser_mode == :save
        set_browser_filename(File.basename(path))
      else
        @browser_load_request = path
        @browser_open = false
      end
    end
  end

  # Up/Down move the selection; Enter activates it. Acts while the browser
  # window (or a child) is focused. Up/Down work even while the search box is
  # focused because a single-line input ignores them. Enter is only polled when
  # no text box is active - otherwise the search box's EnterReturnsTrue handles
  # it (avoiding a double activation).
  private def handle_browser_keyboard(entries : Array({String, String, Symbol})) : Nil
    return if entries.empty?
    return unless LibImGui.is_window_focused(LibImGui::ImGuiFocusedFlags_RootAndChildWindows)

    last = entries.size - 1
    if LibImGui.is_key_pressed(LibImGui::ImGuiKey_DownArrow, true)
      @browser_selected_index = (@browser_selected_index + 1).clamp(0, last)
      @browser_scroll_to_selected = true
    elsif LibImGui.is_key_pressed(LibImGui::ImGuiKey_UpArrow, true)
      @browser_selected_index = (@browser_selected_index - 1).clamp(0, last)
      @browser_scroll_to_selected = true
    end

    if !LibImGui.is_any_item_active && LibImGui.is_key_pressed(LibImGui::ImGuiKey_Enter, false)
      if entry = entries[@browser_selected_index]?
        activate_browser_entry(entry)
      end
    end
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
  # scrollbar's thickness, only reserved when the strip overflows).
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
    full_w = strip_w + 2 * PREVIEW_WIN_PAD
    needs_scroll = full_w > PREVIEW_MAX_W
    preview_w = needs_scroll ? PREVIEW_MAX_W : full_w
    preview_h = PREVIEW_THUMB_H + 2 * PREVIEW_WIN_PAD + (needs_scroll ? PREVIEW_SCROLLBAR_H : 0_f32)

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
    LibImGui.set_next_item_width(-90_f32)
    flags = LibImGui::ImGuiInputTextFlags_EnterReturnsTrue
    submitted = LibImGui.input_text("##save_filename",
      @browser_save_filename_buf.to_unsafe,
      LibC::SizeT.new(@browser_save_filename_buf.size),
      flags, Pointer(Void).null, Pointer(Void).null)

    unless @browser_save_kind == :recording
      LibImGui.same_line(0, 8)
      LibImGui.set_next_item_width(74_f32)
      items = SAVE_FORMATS.map { |(_, _, label)| label }.join('\u{0}') + "\u{0}"
      if LibImGui.combo("##save_format", pointerof(@save_format_index), items, -1)
        rewrite_save_extension
      end
    end

    LibImGui.spacing
    save_btn = LibImGui.button(Gui::Strings::Buttons::SAVE, LibImGui::ImVec2.new(x: 70_f32, y: 0_f32))
    LibImGui.same_line(0, 4)
    if LibImGui.button(Gui::Strings::Buttons::CANCEL, LibImGui::ImVec2.new(x: 70_f32, y: 0_f32))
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
    full = File.join(@browser_dir, name)
    if File.exists?(full)
      @browser_overwrite_pending = true
      LibImGui.open_popup("##confirm_overwrite", 0)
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
    flags = LibImGui::ImGuiWindowFlags_AlwaysAutoResize |
            LibImGui::ImGuiWindowFlags_NoDocking
    if LibImGui.begin_popup_modal("##confirm_overwrite", Pointer(Bool).null, flags)
      if LibImGui.is_key_pressed(LibImGui::ImGuiKey_Escape, false)
        @browser_overwrite_pending = false
        LibImGui.close_current_popup
      end
      ig_text(Gui::Strings::Modals::FILE_EXISTS_OVERWRITE)
      ig_text(File.join(@browser_dir, resolved_save_filename))
      LibImGui.spacing

      if LibImGui.button(Gui::Strings::Buttons::OVERWRITE, LibImGui::ImVec2.new(x: 100_f32, y: 0_f32))
        emit_save_request(File.join(@browser_dir, resolved_save_filename))
        @browser_overwrite_pending = false
        LibImGui.close_current_popup
      end
      LibImGui.same_line(0, 8)
      if LibImGui.button(Gui::Strings::Buttons::CANCEL, LibImGui::ImVec2.new(x: 80_f32, y: 0_f32))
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

  private def list_browser_dir(dir : String) : Array(Tuple(String, Bool))
    entries = [] of Tuple(String, Bool)
    return entries unless Dir.exists?(dir)
    Dir.each(dir) do |name|
      next if name.starts_with?(".")
      full = File.join(dir, name)
      if File.directory?(full)
        entries << {name, true}
      elsif BROWSER_EXTS.any? { |ext| name.downcase.ends_with?(ext) }
        entries << {name, false}
      end
    rescue
    end
    entries.sort_by { |(name, is_dir)| {is_dir ? 0 : 1, name.downcase} }
  end
end
