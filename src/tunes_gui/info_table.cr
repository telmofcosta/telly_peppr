# The label and value table that shows what a file says about itself.
module TunesGui::InfoTable
  # The label column is as wide as the longest label and this much padding, and never more than this
  # share of the window, so the values keep room.
  LABEL_PADDING =  16_f32
  LABEL_SHARE   = 0.5_f32

  # An assumed value is drawn in this colour, with the reason in a tooltip.
  ASSUMED_COLOR = LibImGui::ImVec4.new(x: 1.0_f32, y: 0.75_f32, z: 0.3_f32, w: 1.0_f32)
  ASSUMED_HINT  = "Assumed: this value is not stored in the file."
  # Below this much room for the values the table stops shrinking and scrolls sideways.
  VALUE_MIN_WIDTH = 150_f32

  # Values the file does not store are drawn in a different colour; the tooltip says why.
  def self.draw(id : String, items : Array(Tunes::InfoItem)) : Nil
    table_flags = LibImGui::ImGuiTableFlags_RowBg | LibImGui::ImGuiTableFlags_BordersInner |
                  LibImGui::ImGuiTableFlags_NoBordersInBody
    label_width = label_width(items)
    # Only a table too narrow for its values scrolls sideways. A scrolling table fills the height left and
    # scrolls up and down on its own, and its vertical scrollbar would then need a horizontal one; a plain
    # table is as high as its rows, and the window around it scrolls.
    needed = label_width + Gui::UiScale.px(VALUE_MIN_WIDTH)
    sideways = LibImGui.get_content_region_avail.x < needed
    table_flags |= LibImGui::ImGuiTableFlags_ScrollX if sideways
    # ImGui keeps a column's width after the first frame, so a new width needs a new table id.
    return unless LibImGui.begin_table("#{id}#{label_width.to_i}#{sideways ? "x" : ""}", 2, table_flags,
                    LibImGui::ImVec2.new(x: 0_f32, y: 0_f32), sideways ? needed : 0_f32)
    LibImGui.table_setup_column("Item".to_unsafe, LibImGui::ImGuiTableColumnFlags_WidthFixed, label_width, 0_u32)
    LibImGui.table_setup_column("Value".to_unsafe, LibImGui::ImGuiTableColumnFlags_WidthStretch, 0_f32, 0_u32)
    items.each do |item|
      LibImGui.table_next_row(0, 0_f32)
      LibImGui.table_next_column
      LibImGui.text(item.label.to_unsafe, nil)
      LibImGui.table_next_column
      draw_value(item)
    end
    LibImGui.end_table
  end

  private def self.draw_value(item : Tunes::InfoItem) : Nil
    LibImGui.push_style_color(LibImGui::ImGuiCol_Text, ASSUMED_COLOR) if item.assumed
    LibImGui.push_text_wrap_pos(0_f32)
    LibImGui.text(item.value.to_unsafe, nil)
    LibImGui.pop_text_wrap_pos
    LibImGui.pop_style_color(1) if item.assumed
    return unless item.assumed && LibImGui.begin_item_tooltip
    LibImGui.text(ASSUMED_HINT.to_unsafe, nil)
    LibImGui.end_tooltip
  end

  private def self.label_width(items : Array(Tunes::InfoItem)) : Float32
    no_end = Pointer(UInt8).null
    longest = items.max_of? { |item| LibImGui.calc_text_size(item.label, no_end, false, -1_f32).x } || 0_f32
    {longest + Gui::UiScale.px(LABEL_PADDING), LibImGui.get_content_region_avail.x * LABEL_SHARE}.min
  end
end
