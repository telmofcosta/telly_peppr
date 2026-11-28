require "../bindings/imgui"
require "../core/file_listing"

# A file list to draw inside an ImGui window: the current directory, a fuzzy
# search box and the entries, with keyboard navigation. Double-click or Enter
# opens a directory or picks a file; the picked path waits in `take_picked`.
#
# The list does not decide what picking a file means, nor whether the window
# stays open: that belongs to the window that owns it.
class Gui::FileList
  HINT_COLOR    = LibImGui::ImVec4.new(x: 0.60_f32, y: 0.60_f32, z: 0.60_f32, w: 1_f32)
  PLAYING_COLOR = LibImGui::ImVec4.new(x: 0.45_f32, y: 0.90_f32, z: 0.50_f32, w: 1_f32)

  property dir : String
  property extensions : Array(String)
  getter selected_index : Int32 = 0
  # The file being played, if the owner plays one: its row is drawn in a different colour.
  property playing_path : String? = nil
  # Whether the search box is shown and the list filtered by it.
  property? searchable : Bool = true

  # The screen x where the list ends (before its scrollbar). A row's own rectangle is as wide as its
  # name, so a long name runs past this edge; a window placed beside the list should use this instead.
  getter right_edge : Float32 = 0_f32

  # Called for the selected row right after it is drawn, so the owner can read
  # its rectangle (`LibImGui.get_item_rect_min`, `LibImGui.get_item_rect_max`) and the entry shown.
  property on_selected_row : Proc(Gui::FileListing::Entry, Nil)? = nil

  # Called for the row under the mouse (if any) right after it is drawn, with the same use. Not called while
  # `keyboard_selection?` is true: the mouse resting over a row says nothing then.
  property on_hovered_row : Proc(Gui::FileListing::Entry, Nil)? = nil

  # True from a key press that moved the selection until the mouse moves or clicks a row. Then the selected
  # row is the one the user is pointing at, as the hovered row is for the mouse.
  getter? keyboard_selection : Bool = false

  @picked : String? = nil
  @search_buf = Bytes.new(256)
  @focus_search = false
  @last_query = ""
  # Set when the list is moved onto a file on purpose (`reveal`): the row is put in the middle. Moving the
  # selection with the keys only scrolls as far as it takes to keep the row in view.
  @scroll_to_selected = false
  @keep_selected_visible = false
  @last_mouse = LibImGui::ImVec2.new(x: -1_f32, y: -1_f32)

  @listing = Gui::FileListing::Cache.new

  def initialize(@dir : String, @extensions : Array(String))
  end

  # The file picked since the last call, if any.
  def take_picked : String?
    path = @picked
    @picked = nil
    path
  end

  # Shows *dir* and puts the selection on *path*, if the file is listed.
  def reveal(path : String) : Nil
    @dir = File.dirname(path)
    clear_search
    index = @listing.entries(@dir, @extensions).index { |entry| entry[1] == path }
    @selected_index = index || 0
    @scroll_to_selected = true
  end

  # The file *step* places after (or before, if negative) *path* in its directory, if there is one.
  def neighbor(path : String, step : Int32) : String?
    Gui::FileListing.neighbor_among(@listing.entries(File.dirname(path), @extensions), path, step)
  end

  def focus_search : Nil
    @focus_search = true
  end

  # Puts the selection back on the first entry. With *search_too*, also empties the search box and
  # asks for it to be focused.
  def rewind(search_too : Bool = false) : Nil
    @selected_index = 0
    return unless search_too
    clear_search
    @focus_search = true
  end

  # Draws the path, the search box and the list; the list takes the rest of the window.
  def draw : Nil
    draw { }
  end

  # Like `draw`, with the block run between the path and the search box.
  def draw(& : ->) : Nil
    LibImGui.text(@dir.to_unsafe, nil)
    LibImGui.separator
    yield
    draw_search if searchable?
    entries = Gui::FileListing.search(@listing.entries(@dir, @extensions), query)
    if (current = query) != @last_query
      @last_query = current
      @selected_index = 0
    end
    @selected_index = @selected_index.clamp(0, {entries.size - 1, 0}.max)
    note_mouse_movement
    handle_keyboard(entries)
    LibImGui.begin_child("##file_list", LibImGui::ImVec2.new(x: 0_f32, y: 0_f32), 0, 0)
    draw_entries(entries)
    if entries.empty? && !query.empty?
      LibImGui.text_colored(HINT_COLOR, Gui::Strings::Browser::NO_MATCHES.to_unsafe)
    end
    LibImGui.end_child
  end

  # The keys hand the list over to the keyboard; moving the mouse takes it back.
  private def note_mouse_movement : Nil
    mouse = LibImGui.get_mouse_pos
    return if mouse.x == @last_mouse.x && mouse.y == @last_mouse.y
    @last_mouse = mouse
    @keyboard_selection = false
  end

  private def query : String
    String.new(@search_buf.to_unsafe)
  end

  private def clear_search : Nil
    @search_buf.to_unsafe.clear(@search_buf.size)
    @last_query = ""
  end

  # Focused on the frame after `focus_search`. Enter is left to `handle_keyboard`; the box is made
  # inactive by Enter (EnterReturnsTrue), so `handle_keyboard` sees no active item and reads the key.
  private def draw_search : Nil
    if @focus_search
      LibImGui.set_keyboard_focus_here(0)
      @focus_search = false
    end
    LibImGui.set_next_item_width(-1_f32)
    LibImGui.input_text_with_hint("##file_search", Gui::Strings::Browser::SEARCH_HINT,
      @search_buf.to_unsafe, LibC::SizeT.new(@search_buf.size), LibImGui::ImGuiInputTextFlags_EnterReturnsTrue,
      Pointer(Void).null, Pointer(Void).null)
    LibImGui.separator
  end

  private def draw_entries(entries : Array(Gui::FileListing::Entry)) : Nil
    @right_edge = LibImGui.get_cursor_screen_pos.x + LibImGui.get_content_region_avail.x
    entries.each_with_index do |entry, index|
      name, _, kind = entry
      icon = kind == :file ? Gui::Strings::Icons::BROWSER_FILE : Gui::Strings::Icons::BROWSER_FOLDER
      selected = index == @selected_index
      playing = kind == :file && entry[1] == @playing_path
      LibImGui.push_style_color(LibImGui::ImGuiCol_Text, PLAYING_COLOR) if playing
      clicked = LibImGui.selectable("#{icon}  #{name}", selected, LibImGui::ImGuiSelectableFlags_AllowDoubleClick,
        LibImGui::ImVec2.new(x: 0_f32, y: 0_f32))
      LibImGui.pop_style_color(1) if playing
      if clicked
        @selected_index = index
        @keyboard_selection = false
        activate(entry) if LibImGui.is_mouse_double_clicked(LibImGui::ImGuiMouseButton_Left)
      end
      @on_hovered_row.try(&.call(entry)) if LibImGui.is_item_hovered(0) && !@keyboard_selection
      if selected
        if @scroll_to_selected
          LibImGui.set_scroll_here_y(0.5_f32)
        elsif @keep_selected_visible
          LibImGui.scroll_to_item(LibImGui::ImGuiScrollFlags_KeepVisibleEdgeY)
        end
        @on_selected_row.try(&.call(entry))
      end
    end
    @scroll_to_selected = false
    @keep_selected_visible = false
  end

  private def activate(entry : Gui::FileListing::Entry) : Nil
    _, path, kind = entry
    if kind == :file
      @picked = path
    else
      @dir = path
      @selected_index = 0
      clear_search
      @focus_search = true
    end
  end

  # Up and Down move the selection and Enter opens it, while the window is focused. A single-line
  # input ignores Up and Down, so they work from the search box too. Enter is only read when no
  # text box is active; the search box stops being active as soon as Enter is pressed in it.
  private def handle_keyboard(entries : Array(Gui::FileListing::Entry)) : Nil
    return if entries.empty?
    return unless LibImGui.is_window_focused(LibImGui::ImGuiFocusedFlags_RootAndChildWindows)
    last = entries.size - 1
    if LibImGui.is_key_pressed(LibImGui::ImGuiKey_DownArrow, true)
      @selected_index = (@selected_index + 1).clamp(0, last)
      @keep_selected_visible = true
      @keyboard_selection = true
    elsif LibImGui.is_key_pressed(LibImGui::ImGuiKey_UpArrow, true)
      @selected_index = (@selected_index - 1).clamp(0, last)
      @keep_selected_visible = true
      @keyboard_selection = true
    end
    if !LibImGui.is_any_item_active && LibImGui.is_key_pressed(LibImGui::ImGuiKey_Enter, false)
      if entry = entries[@selected_index]?
        activate(entry)
      end
    end
  end
end
