# Storage window: merged tape + floppy + betadisk tabs with transport controls,
# segment tables, and sector-access heatmaps.

class Gui::ImGuiPanels
  def draw_storage_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @storage_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::STORAGE, pointerof(@storage_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu

      state = emu.fdc_state
      has_floppy = !state.nil? && emu.model == "+3"
      has_betadisk = !state.nil? && !emu.beta_fdc.nil?

      if LibImGui.begin_tab_bar("##storage_tabs", 0)
        draw_storage_tab(Gui::Strings::Storage::TAB_TAPE, :tape, true) { draw_tape_contents(emu) }
        draw_storage_tab(Gui::Strings::Storage::TAB_FLOPPY, :floppy, has_floppy) do
          draw_disk_contents(emu, state) if state
        end
        draw_storage_tab(Gui::Strings::Storage::TAB_BETADISK, :betadisk, has_betadisk) do
          draw_disk_contents(emu, state) if state
        end
        LibImGui.end_tab_bar
      end

      @storage_tab_request = nil
    end
    LibImGui.end_window
  end

  private def draw_storage_tab(label : String, tab : Symbol, enabled : Bool, &) : Nil
    flags = (@storage_tab_request == tab && enabled) ? LibImGui::ImGuiTabItemFlags_SetSelected : 0
    LibImGui.begin_disabled(!enabled)
    if LibImGui.begin_tab_item(label, Pointer(Bool).null, flags)
      yield
      LibImGui.end_tab_item
    end
    LibImGui.end_disabled
  end

  # --- Tape contents ---

  private def draw_tape_contents(emu : Api::TellyPeppr) : Nil
    tape = emu.tape
    if tape.nil?
      LibImGui.push_font(Pointer(Void).null, TRANSPORT_ICON_FONT_SIZE)
      tbtn = LibImGui::ImVec2.new(x: px(TRANSPORT_ICON_FONT_SIZE + 12), y: 0_f32)
      open_load_browser if LibImGui.button(Gui::Strings::Icons::BROWSER_FILE, tbtn)
      LibImGui.pop_font
      LibImGui.same_line(0, px(8))
      ig_text(Gui::Strings::Storage::NO_TAPE)
    else
      draw_tape_transport(emu, tape)
      LibImGui.spacing
      LibImGui.separator
      LibImGui.spacing
      draw_tape_segments(emu, tape)
    end
  end

  private def draw_tape_transport(emu : Api::TellyPeppr, tape : Spectrum::Tape::Cassette) : Nil
    current = tape.current_segment_index
    at_start = tape.pulse_index == 0
    at_end = tape.finished?
    LibImGui.push_font(Pointer(Void).null, TRANSPORT_ICON_FONT_SIZE)
    tbtn = LibImGui::ImVec2.new(x: px(TRANSPORT_ICON_FONT_SIZE + 12), y: 0_f32)

    LibImGui.begin_disabled(at_start)
    tape.rewind if LibImGui.button(Gui::Strings::Icons::TRANSPORT_SKIP_PREV, tbtn)
    LibImGui.end_disabled

    LibImGui.same_line(0, px(4))
    LibImGui.begin_disabled(current <= 0)
    if LibImGui.button(Gui::Strings::Icons::TRANSPORT_STEP_BACK, tbtn)
      tape.seek_to_segment(current - 1, emu.cpu.tstates)
    end
    LibImGui.end_disabled

    LibImGui.same_line(0, px(4))
    if tape.playing?
      tape.playing = false if LibImGui.button(Gui::Strings::Icons::TRANSPORT_STOP, tbtn)
    else
      LibImGui.begin_disabled(at_end)
      if LibImGui.button(Gui::Strings::Icons::TRANSPORT_PLAY, tbtn)
        tape.seek_to_segment(0, emu.cpu.tstates) if current < 0
        tape.resume(emu.cpu.tstates)
      end
      LibImGui.end_disabled
    end

    LibImGui.same_line(0, px(4))
    LibImGui.begin_disabled(at_end || current >= tape.segments.size - 1)
    tape.advance_to_next_segment(emu.cpu.tstates) if LibImGui.button(Gui::Strings::Icons::TRANSPORT_STEP_FWD, tbtn)
    LibImGui.end_disabled

    LibImGui.same_line(0, px(12))
    open_load_browser if LibImGui.button(Gui::Strings::Icons::TRANSPORT_EJECT, tbtn)
    LibImGui.pop_font

    LibImGui.same_line(0, px(8))
    status = if tape.playing?
               Gui::Strings::Storage::TAPE_PLAYING
             elsif at_end
               Gui::Strings::Storage::TAPE_FINISHED
             else
               Gui::Strings::Storage::TAPE_STOPPED
             end
    ig_text(status)
  end

  private def draw_tape_segments(emu : Api::TellyPeppr, tape : Spectrum::Tape::Cassette) : Nil
    current = tape.current_segment_index
    ig_text(tape.file_name || "")
    events = tape.events
    if events.empty?
      ig_text(Gui::Strings::Storage::SEGMENTS_FMT % tape.segments.size)
    else
      ig_text(Gui::Strings::Storage::BLOCKS_FMT % events.size)
      draw_tape_loader_summary(events)
    end
    return if events.empty?

    LibImGui.checkbox(Gui::Strings::Checkboxes::SHOW_METADATA, pointerof(@tape_show_metadata))
    LibImGui.same_line(0_f32, px(12))
    prev_follow = @tape_follow_current
    LibImGui.checkbox(Gui::Strings::Checkboxes::FOLLOW, pointerof(@tape_follow_current))
    @tape_last_followed_current = -1 if !prev_follow && @tape_follow_current

    flags = LibImGui::ImGuiTableFlags_Resizable |
            LibImGui::ImGuiTableFlags_RowBg |
            LibImGui::ImGuiTableFlags_ScrollY
    outer_size = LibImGui::ImVec2.new(x: 0_f32, y: -1_f32)
    return unless LibImGui.begin_table("##tape_table", 4, flags, outer_size, 0_f32)
    cur_scroll_y = LibImGui.get_scroll_y
    if @tape_follow_current && !@tape_pending_scroll
      if (cur_scroll_y - @tape_prev_scroll_y).abs > 0.5_f32
        @tape_follow_current = false
      end
    end
    @tape_pending_scroll = false

    fixed = LibImGui::ImGuiTableColumnFlags_WidthFixed
    stretch = LibImGui::ImGuiTableColumnFlags_WidthStretch
    LibImGui.table_setup_column(Gui::Strings::Tables::TAPE_NUMBER, fixed, px(50), 0_u32)
    LibImGui.table_setup_column(Gui::Strings::Tables::TAPE_CONTENT, stretch, 0_f32, 0_u32)
    LibImGui.table_setup_column(Gui::Strings::Tables::TAPE_SIZE, fixed, px(70), 0_u32)
    LibImGui.table_setup_column(Gui::Strings::Tables::TAPE_LENGTH, fixed, px(90), 0_u32)
    LibImGui.table_setup_scroll_freeze(0, 1)
    LibImGui.table_headers_row

    group_ends = compute_group_ends(events)
    block_numbers = compute_block_numbers(events, @tape_show_metadata)
    draw_tape_event_range(emu, tape, events, 0, events.size,
      current, tape.pulse_index, group_ends, block_numbers, @tape_show_metadata)
    @tape_prev_scroll_y = LibImGui.get_scroll_y
    LibImGui.end_table
  end

  # Distinct loaders detected across the tape, in first-seen order. The loader
  # is largely a tape-wide property (propagated from TZX metadata), so a single
  # header tag replaces the former per-block "Loader" column.
  private def draw_tape_loader_summary(events : Array(Spectrum::Tape::Event)) : Nil
    loaders = [] of String
    events.each do |evt|
      name = evt.loader_name
      loaders << name if name && !loaders.includes?(name)
    end
    return if loaders.empty?
    LibImGui.same_line(0_f32, px(8))
    push_text_color(TAPE_LOADER_COLOR)
    ig_text(loaders.join(", "))
    LibImGui.pop_style_color(1)
  end

  private def metadata_event?(evt : Spectrum::Tape::Event) : Bool
    case evt.kind
    when .text_description?, .message_block?, .archive_info?,
         .hardware_type?, .custom_info?
      true
    else
      false
    end
  end

  # The two TZX comment rows: 0x30 Text Description and the comment field
  # (type 0xFF) of 0x32 Archive Info. The parser labels both "Comment".
  private def comment_event?(evt : Spectrum::Tape::Event) : Bool
    (evt.kind.text_description? || evt.kind.archive_info?) && evt.label == "Comment"
  end

  private def compute_block_numbers(events : Array(Spectrum::Tape::Event),
                                    show_metadata : Bool) : Array(Int32)
    numbers = Array(Int32).new(events.size, 0)
    counter = 0
    events.each_with_index do |evt, i|
      numbers[i] = counter
      transparent = evt.kind.group_start? || evt.kind.group_end? ||
                    (!show_metadata && metadata_event?(evt))
      counter += 1 unless transparent
    end
    numbers
  end

  private def compute_group_ends(events : Array(Spectrum::Tape::Event)) : Hash(Int32, Int32)
    ends = {} of Int32 => Int32
    stack = [] of Int32
    events.each_with_index do |evt, i|
      case evt.kind
      when .group_start? then stack << i
      when .group_end?
        if start = stack.pop?
          ends[start] = i
        end
      else
      end
    end
    ends
  end

  private def format_tape_duration(seconds : Float64) : String
    "%.1fs" % seconds
  end

  # Drops a trailing "(N bytes)" from a block name - the byte count now lives
  # in the dedicated Size column, so it would be redundant in the Content cell.
  private def strip_byte_suffix(name : String) : String
    name.sub(/\s*\(\d+ bytes\)\z/, "")
  end

  private def draw_tape_event_range(emu : Api::TellyPeppr, tape : Spectrum::Tape::Cassette,
                                    events : Array(Spectrum::Tape::Event),
                                    from : Int32, until_idx : Int32,
                                    current : Int32, pulse_idx : Int32,
                                    group_ends : Hash(Int32, Int32),
                                    block_numbers : Array(Int32),
                                    show_metadata : Bool) : Nil
    i = from
    while i < until_idx
      evt = events[i]
      if evt.kind.group_start?
        end_idx = group_ends[i]? || until_idx
        end_pulse = end_idx < events.size ? events[end_idx].pulse_start : Int32::MAX
        contains_current = pulse_idx >= evt.pulse_start && pulse_idx < end_pulse
        open = draw_tape_group_row(tape, evt, i, block_numbers[i], end_pulse,
          contains_current, pulse_idx, current)
        if open
          draw_tape_event_range(emu, tape, events, i + 1, end_idx,
            current, pulse_idx, group_ends, block_numbers, show_metadata)
          LibImGui.tree_pop
        end
        i = end_idx + 1
      elsif evt.kind.group_end?
        i += 1
      elsif !show_metadata && metadata_event?(evt)
        i += 1
      else
        draw_tape_event_row(emu, tape, evt, i, block_numbers[i], current, pulse_idx)
        i += 1
      end
    end
  end

  private def draw_tape_group_row(tape : Spectrum::Tape::Cassette, evt : Spectrum::Tape::Event,
                                  i : Int32, block_number : Int32, end_pulse : Int32,
                                  contains_current : Bool, pulse_idx : Int32,
                                  current : Int32) : Bool
    LibImGui.table_next_row(0, 0_f32)
    LibImGui.table_next_column
    tint = tape_row_color(evt.category)
    push_text_color(tint) if tint
    flags = LibImGui::ImGuiTreeNodeFlags_SpanAllColumns
    open = LibImGui.tree_node_ex("##{block_number}##g#{i}", flags)
    if @tape_follow_current && contains_current && !open &&
       @tape_last_followed_current != current
      LibImGui.set_scroll_here_y(0.5_f32)
      @tape_last_followed_current = current
      @tape_pending_scroll = true
    end
    LibImGui.table_next_column
    prefix = contains_current ? "#{Gui::Strings::Icons::PLAYHEAD} " : ""
    ig_text("#{prefix}#{evt.detail.empty? ? Gui::Strings::Storage::GROUP_FALLBACK : evt.detail}")
    LibImGui.table_next_column
    ig_text("")
    LibImGui.table_next_column
    duration = tape.pulse_range_seconds(evt.pulse_start, end_pulse - evt.pulse_start)
    if contains_current && end_pulse > evt.pulse_start
      span = end_pulse - evt.pulse_start
      progress = ((pulse_idx - evt.pulse_start).to_f32 / span).clamp(0.0_f32, 1.0_f32)
      draw_tape_length_progress(progress, duration)
    else
      draw_right_aligned_text(format_tape_duration(duration))
    end
    LibImGui.pop_style_color(1) if tint
    open
  end

  # ameba:disable Metrics/CyclomaticComplexity
  private def draw_tape_event_row(emu : Api::TellyPeppr, tape : Spectrum::Tape::Cassette,
                                  evt : Spectrum::Tape::Event, i : Int32,
                                  block_number : Int32,
                                  current : Int32, pulse_idx : Int32) : Nil
    is_current = evt.segment_index >= 0 && evt.segment_index == current
    LibImGui.table_next_row(0, 0_f32)
    tint = tape_row_color(evt.category)
    push_text_color(tint) if tint
    LibImGui.table_next_column
    draw_right_aligned_text(block_number.to_s)
    LibImGui.table_next_column
    if evt.data_event?
      primary = strip_byte_suffix(evt.detail)
      primary = evt.label if primary.empty?
      secondary = ""
    else
      primary = evt.label
      secondary = evt.detail
    end
    sel_flags = LibImGui::ImGuiSelectableFlags_SpanAllColumns
    row_size = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
    start_x = LibImGui.get_cursor_pos_x
    start_y = LibImGui.get_cursor_pos_y
    if LibImGui.selectable("##cur#{i}", is_current, sel_flags, row_size)
      target = if evt.data_event?
                 evt.segment_index
               else
                 tape.segment_at_or_after(evt.pulse_start)
               end
      tape.seek_to_segment(target, emu.cpu.tstates) if target >= 0
    end
    # The row clips a long comment and runs its lines together, so the whole
    # row shows the full comment on hover. TZX separates text lines with 0x0D.
    if comment_event?(evt) && LibImGui.begin_item_tooltip
      ig_text_wrapped(evt.detail.gsub(/\r\n?/, "\n"))
      LibImGui.end_tooltip
    end
    LibImGui.set_cursor_pos_x(start_x)
    LibImGui.set_cursor_pos_y(start_y)
    ig_text(primary)
    unless secondary.empty?
      LibImGui.same_line(0_f32, 0_f32)
      push_text_color(TAPE_DETAIL_DIM_COLOR)
      ig_text(" - #{secondary}")
      LibImGui.pop_style_color(1)
    end
    # Tooltip carries the full original strings (block type + unstripped
    # detail) that the merged cell trims away - but only when it actually adds
    # something over what's already on screen.
    visible = secondary.empty? ? primary : "#{primary} - #{secondary}"
    full = evt.detail.empty? ? evt.label : "#{evt.label} - #{evt.detail}"
    if full != visible && LibImGui.begin_item_tooltip
      ig_text(full)
      LibImGui.end_tooltip
    end
    LibImGui.table_next_column
    if evt.data_event?
      # data_size is the full on-tape block (flag + payload + checksum); the
      # loaded payload is 2 bytes less. Show the loaded size, with the tape
      # block size in the tooltip.
      block_bytes = tape.segments[evt.segment_index].data_size
      loaded_bytes = {block_bytes - 2, 0}.max
      draw_right_aligned_text("#{loaded_bytes} B")
      if LibImGui.begin_item_tooltip
        ig_text("1 (flags) + #{loaded_bytes} (payload) + 1 (checksum)")
        LibImGui.end_tooltip
      end
    else
      ig_text("")
    end
    LibImGui.table_next_column
    if evt.pulse_count > 0
      duration = tape.pulse_range_seconds(evt.pulse_start, evt.pulse_count)
      if is_current
        progress = ((pulse_idx - evt.pulse_start).to_f32 / evt.pulse_count).clamp(0.0_f32, 1.0_f32)
        draw_tape_length_progress(progress, duration)
      else
        draw_right_aligned_text(format_tape_duration(duration))
      end
    else
      ig_text("")
    end
    if @tape_follow_current && is_current &&
       @tape_last_followed_current != current
      LibImGui.set_scroll_here_y(0.5_f32)
      @tape_last_followed_current = current
      @tape_pending_scroll = true
    end
    LibImGui.pop_style_color(1) if tint
  end

  private def draw_right_aligned_text(text : String) : Nil
    size = LibImGui.calc_text_size(text, nil, false, -1.0_f32)
    avail = LibImGui.get_content_region_avail.x
    LibImGui.set_cursor_pos_x(LibImGui.get_cursor_pos_x + avail - size.x)
    ig_text(text)
  end

  private def draw_tape_length_progress(progress : Float32, seconds : Float64) : Nil
    bar_size = LibImGui::ImVec2.new(x: -1_f32, y: LibImGui.get_text_line_height)
    zero_padding = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
    LibImGui.push_style_var(LibImGui::ImGuiStyleVar_FramePadding, zero_padding)
    LibImGui.progress_bar(progress, bar_size, format_tape_duration(seconds))
    LibImGui.pop_style_var(1)
  end

  # --- Disk contents ---

  private def draw_disk_contents(emu : Api::TellyPeppr, state) : Nil
    draw_disk_controls(emu, state)
    LibImGui.spacing
    LibImGui.separator
    LibImGui.spacing
    draw_disk_status(emu, state)
    LibImGui.spacing
    LibImGui.separator
    LibImGui.spacing
    if emu.fdc
      draw_disk_heatmap(emu)
    elsif emu.beta_fdc
      draw_betadisk_heatmap(emu)
    end
  end

  private def draw_disk_controls(emu : Api::TellyPeppr,
                                 state : NamedTuple(motor: Bool, current_cyl: UInt8,
                                   write_protected: Bool, file_name: String?)) : Nil
    LibImGui.push_font(Pointer(Void).null, TRANSPORT_ICON_FONT_SIZE)
    tbtn = LibImGui::ImVec2.new(x: px(TRANSPORT_ICON_FONT_SIZE + 12), y: 0_f32)

    if state[:file_name].nil?
      open_load_browser if LibImGui.button(Gui::Strings::Icons::BROWSER_FILE, tbtn)
      LibImGui.pop_font
      LibImGui.same_line(0, px(8))
      ig_text(Gui::Strings::Storage::NO_DISK)
    else
      if LibImGui.button(Gui::Strings::Icons::TRANSPORT_EJECT, tbtn)
        emu.disk_eject
      end
      LibImGui.same_line(0, px(4))
      open_load_browser if LibImGui.button(Gui::Strings::Icons::BROWSER_FILE, tbtn)
      LibImGui.pop_font
      LibImGui.same_line(0, px(8))
      ig_text(state[:motor] ? Gui::Strings::Storage::MOTOR_ON : Gui::Strings::Storage::IDLE)
    end
  end

  private def draw_disk_status(emu : Api::TellyPeppr,
                               state : NamedTuple(motor: Bool, current_cyl: UInt8,
                                 write_protected: Bool, file_name: String?)) : Nil
    if name = state[:file_name]
      ig_text(name)
    else
      ig_text(Gui::Strings::Storage::NO_DISK_BODY)
    end
    ig_text(Gui::Strings::Storage::DRIVE_A)
    ig_text(Gui::Strings::Storage::HEAD_FMT % state[:current_cyl])
    if disk = emu.disk
      draw_disk_geometry(disk)
    end
    if state[:write_protected]
      ig_text(Gui::Strings::Storage::WRITE_PROTECTED)
    end
  end

  private def draw_disk_geometry(disk : Spectrum::Disk::Plus3::Disk | Spectrum::Disk::Beta::BetaDisk) : Nil
    case disk
    in Spectrum::Disk::Plus3::Disk
      ig_text(Gui::Strings::Storage::PLUS3_GEOMETRY_FMT % {disk.cylinders, disk.heads, disk.total_sectors})
    in Spectrum::Disk::Beta::BetaDisk
      ig_text(Gui::Strings::Storage::BETADISK_GEOMETRY_FMT %
              {disk.cylinders, disk.sides, Spectrum::Disk::Beta::BetaDisk::SECTORS_PER_TRK})
    end
  end

  # --- +3 µPD765 heatmap ---

  HEATMAP_CELL            =         10_f32
  HEATMAP_GAP             =          1_f32
  HEATMAP_COLOR_COLD      = 0xFF404040_u32
  HEATMAP_COLOR_HOT       = 0xFF66D966_u32
  HEATMAP_COLOR_HOT_SIDE1 = 0xFFE6A966_u32
  HEATMAP_COLOR_ABSENT    = 0xFF202020_u32

  BETADISK_HEATMAP_CELL = 5_f32
  BETADISK_HEATMAP_GAP  = 1_f32

  private def draw_disk_heatmap(emu : Api::TellyPeppr) : Nil
    drive = emu.fdc
    return if drive.nil?
    disk = drive.disk
    return if disk.nil?

    draw_plus3_position_label(drive)
    LibImGui.spacing

    cells_per_row = disk.tracks.each_value.max_of?(&.sectors.size) || 0
    return if cells_per_row == 0

    stride = px(HEATMAP_CELL) + HEATMAP_GAP
    canvas_w = cells_per_row * stride
    canvas_h = disk.cylinders.to_f32 * stride

    origin = LibImGui.get_cursor_screen_pos
    LibImGui.dummy(LibImGui::ImVec2.new(x: canvas_w, y: canvas_h))
    draw_list = LibImGui.get_window_draw_list

    disk.cylinders.to_i32.times do |cyl|
      cyl_u = cyl.to_u8
      track = disk.track(cyl_u, 0_u8)
      y0 = origin.y + cyl * stride
      if track.nil?
        x0 = origin.x
        LibImGui.draw_list_add_rect_filled(draw_list,
          LibImGui::ImVec2.new(x: x0, y: y0),
          LibImGui::ImVec2.new(x: x0 + px(HEATMAP_CELL), y: y0 + px(HEATMAP_CELL)),
          HEATMAP_COLOR_ABSENT, 0_f32, 0)
        next
      end
      track.sectors.each_with_index do |sector, col|
        x0 = origin.x + col * stride
        draw_plus3_heatmap_cell(draw_list, x0, y0, HEATMAP_COLOR_COLD)
        overlay = plus3_heatmap_cell_overlay(drive, cyl_u, 0_u8, sector.sector_id)
        draw_plus3_heatmap_cell(draw_list, x0, y0, overlay) if overlay
      end
    end

    LibImGui.spacing
    ig_text(Gui::Strings::Storage::SECTORS_READ_FMT % drive.access_count)
  end

  private def plus3_heatmap_cell_overlay(drive : Spectrum::Disk::Plus3::Plus3Fdc,
                                         cyl : UInt8, head : UInt8, sector_id : UInt8) : UInt32?
    op = drive.opacity(cyl, head, sector_id)
    return if op == 0
    (HEATMAP_COLOR_HOT & 0x00FFFFFF_u32) | (op.to_u32 << 24)
  end

  private def draw_plus3_heatmap_cell(draw_list : Void*,
                                      x0 : Float32, y0 : Float32, color : UInt32) : Nil
    LibImGui.draw_list_add_rect_filled(draw_list,
      LibImGui::ImVec2.new(x: x0, y: y0),
      LibImGui::ImVec2.new(x: x0 + px(HEATMAP_CELL), y: y0 + px(HEATMAP_CELL)),
      color, 0_f32, 0)
  end

  HEATMAP_LABEL_BG_ALPHA  = 0x80_u32
  HEATMAP_LABEL_BG_OP_MIN =   192_u8

  private def draw_plus3_position_label(drive : Spectrum::Disk::Plus3::Plus3Fdc) : Nil
    label = "%02d/%d @%02d" % [drive.read_cyl, drive.read_head, drive.read_sector]
    text_size = LibImGui.calc_text_size(label, Pointer(UInt8).null, false, -1_f32)
    pos = LibImGui.get_cursor_screen_pos
    op = drive.opacity(drive.read_cyl, drive.read_head, drive.read_sector)
    if op > HEATMAP_LABEL_BG_OP_MIN
      hot = drive.read_head == 0 ? HEATMAP_COLOR_HOT : HEATMAP_COLOR_HOT_SIDE1
      tint = (hot & 0x00FFFFFF_u32) | (HEATMAP_LABEL_BG_ALPHA << 24)
      LibImGui.draw_list_add_rect_filled(
        LibImGui.get_window_draw_list,
        LibImGui::ImVec2.new(x: pos.x, y: pos.y),
        LibImGui::ImVec2.new(x: pos.x + text_size.x, y: pos.y + text_size.y),
        tint, 0_f32, 0)
    end
    ig_text(label)
  end

  # --- Beta Disk WD1793 heatmap ---

  private def draw_betadisk_heatmap(emu : Api::TellyPeppr) : Nil
    drive = emu.beta_fdc
    return if drive.nil?
    disk = drive.disk
    return if disk.nil?

    ig_text(Gui::Strings::Storage::SIDE_0)
    LibImGui.same_line(0, px(4))
    draw_color_swatch(HEATMAP_COLOR_HOT)
    LibImGui.same_line(0, px(16))
    ig_text(Gui::Strings::Storage::SIDE_1)
    LibImGui.same_line(0, px(4))
    draw_color_swatch(HEATMAP_COLOR_HOT_SIDE1)

    draw_betadisk_position_label(drive)
    LibImGui.spacing

    cyls = disk.cylinders
    sectors = Spectrum::Disk::Beta::BetaDisk::SECTORS_PER_TRK
    sides = disk.sides
    stride = px(BETADISK_HEATMAP_CELL) + BETADISK_HEATMAP_GAP
    cols = sectors * sides
    canvas_w = cols * stride
    canvas_h = cyls * stride

    origin = LibImGui.get_cursor_screen_pos
    LibImGui.dummy(LibImGui::ImVec2.new(x: canvas_w, y: canvas_h))
    draw_list = LibImGui.get_window_draw_list

    cyls.times do |cyl|
      cyl_u = cyl.to_u8
      y0 = origin.y + cyl * stride
      sectors.times do |i|
        sector_id = (i + 1).to_u8
        sides.times do |side|
          side_u = side.to_u8
          col = i * sides + side
          x0 = origin.x + col * stride
          draw_heatmap_cell(draw_list, x0, y0, HEATMAP_COLOR_COLD)
          overlay = heatmap_cell_overlay(drive, cyl_u, side_u, sector_id)
          draw_heatmap_cell(draw_list, x0, y0, overlay) if overlay
        end
      end
    end

    LibImGui.spacing
    ig_text(Gui::Strings::Storage::SECTORS_READ_FMT % drive.access_count)
  end

  private def heatmap_cell_overlay(drive : Spectrum::Disk::Beta::BetaFdc,
                                   cyl : UInt8, side : UInt8, sector_id : UInt8) : UInt32?
    op = drive.opacity(cyl, side, sector_id)
    return if op == 0
    hot = side == 0 ? HEATMAP_COLOR_HOT : HEATMAP_COLOR_HOT_SIDE1
    (hot & 0x00FFFFFF_u32) | (op.to_u32 << 24)
  end

  private def draw_heatmap_cell(draw_list : Void*,
                                x0 : Float32, y0 : Float32, color : UInt32) : Nil
    LibImGui.draw_list_add_rect_filled(draw_list,
      LibImGui::ImVec2.new(x: x0, y: y0),
      LibImGui::ImVec2.new(x: x0 + px(BETADISK_HEATMAP_CELL), y: y0 + px(BETADISK_HEATMAP_CELL)),
      color, 0_f32, 0)
  end

  private def draw_betadisk_position_label(drive : Spectrum::Disk::Beta::BetaFdc) : Nil
    label = "%02d/%d @%02d" % [drive.head_cylinder, drive.side, drive.sector]
    text_size = LibImGui.calc_text_size(label, Pointer(UInt8).null, false, -1_f32)
    pos = LibImGui.get_cursor_screen_pos
    op = drive.opacity(drive.head_cylinder, drive.side, drive.sector)
    if op > HEATMAP_LABEL_BG_OP_MIN
      hot = drive.side == 0 ? HEATMAP_COLOR_HOT : HEATMAP_COLOR_HOT_SIDE1
      tint = (hot & 0x00FFFFFF_u32) | (HEATMAP_LABEL_BG_ALPHA << 24)
      LibImGui.draw_list_add_rect_filled(
        LibImGui.get_window_draw_list,
        LibImGui::ImVec2.new(x: pos.x, y: pos.y),
        LibImGui::ImVec2.new(x: pos.x + text_size.x, y: pos.y + text_size.y),
        tint, 0_f32, 0)
    end
    ig_text(label)
  end
end
