# Minimal cimgui Crystal bindings - only what the emulator panels need.
#
# Covers context creation, frame lifecycle, window/tab/widget functions,
# and GLFW + OpenGL3 backend integration.

@[Link("cimgui")]
lib LibImGui
  # --- Context ---
  fun create_context = igCreateContext(shared_font_atlas : Void*) : Void*
  fun destroy_context = igDestroyContext(ctx : Void*)
  fun get_io = igGetIO_Nil : Void*
  fun get_main_viewport = igGetMainViewport : Void*

  # --- Frame lifecycle ---
  fun new_frame = igNewFrame
  fun render = igRender
  fun get_draw_data = igGetDrawData : Void*

  # --- Docking ---
  fun dock_space_over_viewport = igDockSpaceOverViewport(dockspace_id : UInt32, viewport : Void*,
                                                         flags : Int32, window_class : Void*) : UInt32
  fun begin_viewport_side_bar = igBeginViewportSideBar(name : UInt8*, viewport : Void*, dir : Int32,
                                                       size : Float32, window_flags : Int32) : Bool
  # Docking layout builder (imgui_internal.h), used to give a first run a default arrangement.
  fun dock_builder_get_node = igDockBuilderGetNode(node_id : UInt32) : Void*
  fun dock_builder_add_node = igDockBuilderAddNode(node_id : UInt32, flags : Int32) : UInt32
  fun dock_builder_set_node_size = igDockBuilderSetNodeSize(node_id : UInt32, size : ImVec2)
  fun dock_builder_split_node = igDockBuilderSplitNode(node_id : UInt32, split_dir : Int32, size_ratio : Float32,
                                                       out_id_at_dir : UInt32*,
                                                       out_id_at_opposite_dir : UInt32*) : UInt32
  fun dock_builder_dock_window = igDockBuilderDockWindow(window_name : UInt8*, node_id : UInt32)
  fun dock_builder_finish = igDockBuilderFinish(node_id : UInt32)
  fun set_next_window_dock_id = igSetNextWindowDockID(dock_id : UInt32, cond : Int32)
  fun get_id = igGetID_Str(str_id : UInt8*) : UInt32

  # --- Windows ---
  fun begin_window = igBegin(name : UInt8*, p_open : Bool*, flags : Int32) : Bool
  fun end_window = igEnd
  fun set_next_window_pos = igSetNextWindowPos(pos : ImVec2, cond : Int32, pivot : ImVec2)
  fun set_next_window_size = igSetNextWindowSize(size : ImVec2, cond : Int32)
  fun set_next_window_size_constraints = igSetNextWindowSizeConstraints(size_min : ImVec2, size_max : ImVec2,
                                                                        callback : Void*, user_data : Void*)
  fun set_window_size = igSetWindowSize_Vec2(size : ImVec2, cond : Int32)
  fun is_window_focused = igIsWindowFocused(flags : Int32) : Bool
  fun is_window_docked = igIsWindowDocked : Bool

  # --- Popups + menu items ---BeginPopupContextItem called right after begin_window attaches a
  # popup to the window's title bar (the "last item" at that point). Right-click triggers it;
  # selecting MenuItem inside is the action.
  fun begin_popup_context_item = igBeginPopupContextItem(str_id : UInt8*, popup_flags : Int32) : Bool
  fun open_popup = igOpenPopup_Str(str_id : UInt8*, popup_flags : Int32)
  fun begin_popup_modal = igBeginPopupModal(name : UInt8*, p_open : Bool*, flags : Int32) : Bool
  fun close_current_popup = igCloseCurrentPopup
  fun end_popup = igEndPopup
  fun menu_item = igMenuItem_Bool(label : UInt8*, shortcut : UInt8*, selected : Bool, enabled : Bool) : Bool
  fun begin_main_menu_bar = igBeginMainMenuBar : Bool
  fun end_main_menu_bar = igEndMainMenuBar
  fun begin_menu = igBeginMenu(label : UInt8*, enabled : Bool) : Bool
  fun end_menu = igEndMenu

  ImGuiPopupFlags_MouseButtonRight = 8 # 2 << 2

  # --- Child windows ---
  fun begin_child = igBeginChild_Str(str_id : UInt8*, size : ImVec2, child_flags : Int32, window_flags : Int32) : Bool
  fun end_child = igEndChild

  # --- Tabs ---
  fun begin_tab_bar = igBeginTabBar(str_id : UInt8*, flags : Int32) : Bool
  fun end_tab_bar = igEndTabBar
  fun begin_tab_item = igBeginTabItem(label : UInt8*, p_open : Bool*, flags : Int32) : Bool
  fun end_tab_item = igEndTabItem

  ImGuiTabItemFlags_SetSelected = 2

  # --- Widgets ---
  fun text = igTextUnformatted(text : UInt8*, text_end : UInt8*)
  fun push_text_wrap_pos = igPushTextWrapPos(wrap_local_pos_x : Float32)
  fun pop_text_wrap_pos = igPopTextWrapPos
  fun image = igImage(tex_ref : ImTextureRef, image_size : ImVec2, uv0 : ImVec2, uv1 : ImVec2)
  fun button = igButton(label : UInt8*, size : ImVec2) : Bool
  fun small_button = igSmallButton(label : UInt8*) : Bool
  fun image_button = igImageButton(str_id : UInt8*, tex_ref : ImTextureRef, image_size : ImVec2,
                                   uv0 : ImVec2, uv1 : ImVec2, bg_col : ImVec4, tint_col : ImVec4) : Bool
  fun checkbox = igCheckbox(label : UInt8*, v : Bool*) : Bool
  fun slider_int = igSliderInt(label : UInt8*, v : Int32*, v_min : Int32, v_max : Int32,
                               format : UInt8*, flags : Int32) : Bool
  fun slider_float = igSliderFloat(label : UInt8*, v : Float32*, v_min : Float32, v_max : Float32,
                                   format : UInt8*, flags : Int32) : Bool

  # Width override for the *next* item only. Negative values mean "fill to right edge minus N px"
  # (e.g. -1 fills exactly to the available content width); positive values pin to that pixel width.
  fun set_next_item_width = igSetNextItemWidth(item_width : Float32)

  # ImGuiSliderFlags. Logarithmic maps the slider's linear travel onto
  # log(value), so e.g. a 10..1000 range puts 100 at the visual midpoint
  # - what the Speed panel wants for fine control around 100% and coarse
  # control out at 1000%.
  ImGuiSliderFlags_Logarithmic = 1 << 5
  ImGuiSliderFlags_NoInput     = 1 << 7
  fun combo = igCombo_Str(label : UInt8*, current_item : Int32*,
                          items_separated_by_zeros : UInt8*,
                          popup_max_height_in_items : Int32) : Bool
  fun radio_button = igRadioButton_Bool(label : UInt8*, active : Bool) : Bool
  fun progress_bar = igProgressBar(fraction : Float32, size_arg : ImVec2, overlay : UInt8*)
  fun begin_disabled = igBeginDisabled(disabled : Bool)
  fun end_disabled = igEndDisabled
  fun selectable = igSelectable_Bool(label : UInt8*, selected : Bool, flags : Int32, size : ImVec2) : Bool
  fun collapsing_header = igCollapsingHeader_TreeNodeFlags(label : UInt8*, flags : Int32) : Bool
  fun tree_node_ex = igTreeNodeEx_Str(label : UInt8*, flags : Int32) : Bool
  fun tree_pop = igTreePop

  # Tooltips. begin_item_tooltip pairs with end_tooltip: it returns true only when the previous item
  # has been hovered long enough that ImGui wants to show a tooltip.
  # begin_tooltip unconditionally opens a tooltip window; the caller must
  # gate it on hover themselves (e.g. via is_item_hovered).
  fun begin_item_tooltip = igBeginItemTooltip : Bool
  fun begin_tooltip = igBeginTooltip : Bool
  fun end_tooltip = igEndTooltip

  # Scroll inspection / control inside the current window. set_scroll_here_y positions the *next*
  # item's vertical centre at center_y_ratio of the window (0.0 = top, 0.5 = middle, 1.0 = bottom);
  # ImGui clamps to valid scroll range so edge rows stay at the edge.
  fun get_scroll_y = igGetScrollY : Float32
  fun set_scroll_here_y = igSetScrollHereY(center_y_ratio : Float32)
  # Scrolls the window so the item just drawn is visible, with the flags below. Declared in imgui_internal.h
  # (ImGuiScrollFlags), but exported by the library.
  fun scroll_to_item = igScrollToItem(flags : Int32)
  ImGuiScrollFlags_KeepVisibleEdgeY = 1 << 1

  # --- Tables ---
  fun begin_table = igBeginTable(str_id : UInt8*, columns : Int32, flags : Int32,
                                 outer_size : ImVec2, inner_width : Float32) : Bool
  fun end_table = igEndTable
  fun table_next_row = igTableNextRow(row_flags : Int32, min_row_height : Float32)
  fun table_next_column = igTableNextColumn : Bool
  fun table_set_column_index = igTableSetColumnIndex(column_n : Int32) : Bool
  fun table_setup_column = igTableSetupColumn(label : UInt8*, flags : Int32,
                                              init_width_or_weight : Float32, user_id : UInt32)
  fun table_setup_scroll_freeze = igTableSetupScrollFreeze(cols : Int32, rows : Int32)
  fun table_headers_row = igTableHeadersRow

  ImGuiTableFlags_Resizable       = 1
  ImGuiTableFlags_RowBg           = 1 << 6
  ImGuiTableFlags_BordersInner    = 1 << 9 | 1 << 7
  ImGuiTableFlags_NoBordersInBody = 1 << 11
  ImGuiTableFlags_ScrollX         = 1 << 24
  ImGuiTableFlags_ScrollY         = 1 << 25

  ImGuiTableColumnFlags_WidthStretch = 1 << 3
  ImGuiTableColumnFlags_WidthFixed   = 1 << 4

  ImGuiTreeNodeFlags_SpanAllColumns   = 1 << 14
  ImGuiSelectableFlags_SpanAllColumns = 1 << 1
  fun input_int = igInputInt(label : UInt8*, v : Int32*, step : Int32, step_fast : Int32, flags : Int32) : Bool
  fun input_text = igInputText(label : UInt8*, buf : UInt8*, buf_size : LibC::SizeT,
                               flags : Int32, callback : Void*, user_data : Void*) : Bool
  fun input_text_with_hint = igInputTextWithHint(label : UInt8*, hint : UInt8*, buf : UInt8*,
                                                 buf_size : LibC::SizeT, flags : Int32,
                                                 callback : Void*, user_data : Void*) : Bool
  fun set_keyboard_focus_here = igSetKeyboardFocusHere(offset : Int32)
  fun is_key_pressed = igIsKeyPressed_Bool(key : Int32, repeat : Bool) : Bool

  # ImGuiKey enum values from imgui.h. The named-key range starts at 512. We use Escape for
  # popup dismissal and the arrow/enter keys for keyboard navigation in the file browser.
  # ImGui's built-in nav is gated by NavEnableKeyboard (which we don't set), so we poll these
  # explicitly.
  ImGuiKey_LeftArrow  = 513
  ImGuiKey_RightArrow = 514
  ImGuiKey_UpArrow    = 515
  ImGuiKey_DownArrow  = 516
  ImGuiKey_Space      = 524
  ImGuiKey_Enter      = 525
  ImGuiKey_Escape     = 526
  fun invisible_button = igInvisibleButton(str_id : UInt8*, size : ImVec2, flags : Int32) : Bool

  # --- Item state ---
  fun is_item_active = igIsItemActive : Bool
  fun is_any_item_active = igIsAnyItemActive : Bool
  fun is_item_hovered = igIsItemHovered(flags : Int32) : Bool

  # --- Mouse ---
  fun get_mouse_drag_delta = igGetMouseDragDelta(button : Int32, lock_threshold : Float32) : ImVec2
  fun get_mouse_pos = igGetMousePos : ImVec2
  fun reset_mouse_drag_delta = igResetMouseDragDelta(button : Int32)
  fun set_mouse_cursor = igSetMouseCursor(cursor_type : Int32)
  fun is_mouse_double_clicked = igIsMouseDoubleClicked_Nil(button : Int32) : Bool

  ImGuiMouseCursor_ResizeEW = 4
  ImGuiMouseButton_Left     = 0

  ImGuiInputTextFlags_CharsHexadecimal  =    2 # 1 << 1
  ImGuiInputTextFlags_CharsUppercase    =    8 # 1 << 3
  ImGuiInputTextFlags_EnterReturnsTrue  =   64 # 1 << 6
  ImGuiInputTextFlags_AutoSelectAll     = 4096 # 1 << 12
  ImGuiTreeNodeFlags_DefaultOpen        =   32
  ImGuiTreeNodeFlags_OpenOnArrow        = 1 << 7
  ImGuiTreeNodeFlags_SpanAvailWidth     = 1 << 11
  ImGuiSelectableFlags_AllowDoubleClick = 4

  # --- Layout ---
  fun same_line = igSameLine(offset_from_start_x : Float32, spacing : Float32)
  fun separator = igSeparator
  fun spacing = igSpacing
  fun dummy = igDummy(size : ImVec2)
  fun text_colored = igTextColored(col : ImVec4, fmt : UInt8*, ...)
  fun calc_text_size = igCalcTextSize(text : UInt8*, text_end : UInt8*,
                                      hide_text_after_double_hash : Bool,
                                      wrap_width : Float32) : ImVec2
  fun get_content_region_avail = igGetContentRegionAvail : ImVec2
  fun get_font_size = igGetFontSize : Float32
  fun get_cursor_pos_x = igGetCursorPosX : Float32
  fun set_cursor_pos_x = igSetCursorPosX(local_x : Float32)
  fun get_cursor_pos_y = igGetCursorPosY : Float32
  fun set_cursor_pos_y = igSetCursorPosY(local_y : Float32)
  fun get_frame_height = igGetFrameHeight : Float32
  fun get_text_line_height = igGetTextLineHeight : Float32

  fun get_cursor_screen_pos = igGetCursorScreenPos : ImVec2
  # Screen-space bounding box of the last item submitted (e.g. a selectable row).
  fun get_item_rect_min = igGetItemRectMin : ImVec2
  fun get_item_rect_max = igGetItemRectMax : ImVec2
  fun get_window_height = igGetWindowHeight : Float32
  fun get_window_draw_list = igGetWindowDrawList : Void*
  fun get_background_draw_list = igGetBackgroundDrawList(viewport : Void*) : Void*
  # Append a user draw callback to a draw list. ImGui invokes it during
  # RenderDrawData with (draw_list, cmd). We use it to reset the OpenGL sampler
  # binding (see rendering.cr) so per-texture NEAREST/LINEAR filtering is honored.
  fun draw_list_add_callback = ImDrawList_AddCallback(self : Void*, callback : (Void*, Void* -> Void),
                                                      userdata : Void*, userdata_size : LibC::SizeT)
  fun draw_list_add_line = ImDrawList_AddLine(self : Void*, p1 : ImVec2, p2 : ImVec2, col : UInt32, thickness : Float32,
                                              flags : Int32)
  fun draw_list_add_rect_filled = ImDrawList_AddRectFilled(self : Void*, p_min : ImVec2, p_max : ImVec2,
                                                           col : UInt32, rounding : Float32, flags : Int32)
  fun get_color_u32 = igGetColorU32_Col(idx : Int32, alpha_mul : Float32) : UInt32

  # Push the default font at an alternate size (nil font = current); PopFont reverts. Used for
  # status-bar icons rendered larger than the regular UI text.
  fun push_font = igPushFont(font : Void*, font_size_base_unscaled : Float32)
  fun pop_font = igPopFont

  # --- Style ---
  fun style_colors_dark = igStyleColorsDark(style : Void*)
  # vendor/imgui_style_scale.cpp: the dark style with every size and the text times *scale*.
  fun telly_style_scale(scale : Float32) : Void
  fun impl_glfw_get_content_scale_for_window = ImGui_ImplGlfw_GetContentScaleForWindow(window : Void*) : Float32
  fun push_style_color = igPushStyleColor_Vec4(idx : Int32, col : ImVec4)
  fun pop_style_color = igPopStyleColor(count : Int32)
  fun push_style_var = igPushStyleVar_Vec2(idx : Int32, val : ImVec2)
  fun push_style_var_float = igPushStyleVar_Float(idx : Int32, val : Float32)
  fun pop_style_var = igPopStyleVar(count : Int32)

  ImGuiStyleVar_Alpha           =  0
  ImGuiStyleVar_WindowPadding   =  2
  ImGuiStyleVar_FramePadding    = 11
  ImGuiStyleVar_FrameBorderSize = 13
  ImGuiStyleVar_ButtonTextAlign = 38

  # --- ImGuiIO field offsets (arm64 macOS, cimgui docking branch) ---
  # We read fields via pointer arithmetic from igGetIO rather than mapping
  # the full ImGuiIO struct, which is large and version-sensitive.
  #   ConfigFlags  (Int32) @ 0
  #   IniFilename  (UInt8*) @ 32
  #   Fonts        (ImFontAtlas*) @ 56
  IMGUI_IO_CONFIG_FLAGS_OFFSET =  0
  IMGUI_IO_INI_FILENAME_OFFSET = 32
  IMGUI_IO_FONTS_OFFSET        = 56
  fun font_atlas_add_font_from_file = ImFontAtlas_AddFontFromFileTTF(atlas : Void*, filename : UInt8*,
                                                                     size_pixels : Float32,
                                                                     font_cfg : Void*,
                                                                     glyph_ranges : Void*) : Void*

  # --- Settings handler ---Custom ini-section handler. ImGui calls these on load (to restore state
  # from imgui-docking.ini) and on save (to write our section back). TypeHash must equal
  # igImHashStr(TypeName) - ImGui asserts the match.
  struct ImGuiSettingsHandler
    type_name : UInt8*
    type_hash : UInt32
    clear_all_fn : (Void*, ImGuiSettingsHandler*) -> Void
    read_init_fn : (Void*, ImGuiSettingsHandler*) -> Void
    read_open_fn : (Void*, ImGuiSettingsHandler*, UInt8*) -> Void*
    read_line_fn : (Void*, ImGuiSettingsHandler*, Void*, UInt8*) -> Void
    apply_all_fn : (Void*, ImGuiSettingsHandler*) -> Void
    write_all_fn : (Void*, ImGuiSettingsHandler*, Void*) -> Void
    user_data : Void*
  end

  fun add_settings_handler = igAddSettingsHandler(handler : ImGuiSettingsHandler*)
  fun load_ini_settings_from_disk = igLoadIniSettingsFromDisk(filename : UInt8*)
  fun im_hash_str = igImHashStr(data : UInt8*, data_size : LibC::SizeT, seed : UInt32) : UInt32
  fun text_buffer_append = ImGuiTextBuffer_append(self : Void*, str : UInt8*, str_end : UInt8*)

  # --- GLFW + OpenGL3 backend ---
  fun impl_glfw_init_for_opengl = ImGui_ImplGlfw_InitForOpenGL(window : Void*, install_callbacks : Bool) : Bool
  fun impl_glfw_shutdown = ImGui_ImplGlfw_Shutdown
  fun impl_glfw_new_frame = ImGui_ImplGlfw_NewFrame

  fun impl_opengl3_init = ImGui_ImplOpenGL3_Init(glsl_version : UInt8*) : Bool
  fun impl_opengl3_shutdown = ImGui_ImplOpenGL3_Shutdown
  fun impl_opengl3_new_frame = ImGui_ImplOpenGL3_NewFrame
  fun impl_opengl3_render_draw_data = ImGui_ImplOpenGL3_RenderDrawData(draw_data : Void*)

  # --- Structs ---
  struct ImVec2
    x : Float32
    y : Float32
  end

  struct ImVec4
    x : Float32
    y : Float32
    z : Float32
    w : Float32
  end

  # ImTextureRef bundles an optional ImTextureData* with an ImTextureID.
  # The OpenGL3 backend reads tex_id directly as a GLuint, so tex_data
  # is nil and tex_id is the GL texture name cast to UInt64.
  struct ImTextureRef
    tex_data : Void*
    tex_id : UInt64
  end

  # Prefix of ImGuiViewport (cimgui 1.92, arm64). Only the leading fields are
  # mapped; get_main_viewport returns a pointer we cast to read WorkPos/WorkSize
  # (the screen area minus menu/status bars) for popup placement.
  struct ImGuiViewport
    id : UInt32
    flags : Int32
    pos : ImVec2
    size : ImVec2
    framebuffer_scale : ImVec2
    work_pos : ImVec2
    work_size : ImVec2
  end

  # --- Directions (ImGuiDir_) ---
  ImGuiDir_Left  = 0
  ImGuiDir_Right = 1

  # --- Window flags ---
  ImGuiWindowFlags_None                =      0
  ImGuiWindowFlags_NoMove              =      4
  ImGuiWindowFlags_NoResize            =      2
  ImGuiWindowFlags_NoCollapse          =     32
  ImGuiWindowFlags_NoTitleBar          =      1
  ImGuiWindowFlags_NoScrollbar         =      8
  ImGuiWindowFlags_NoScrollWithMouse   =     16
  ImGuiWindowFlags_NoBackground        =    128
  ImGuiWindowFlags_AlwaysAutoResize    =     64 # 1 << 6
  ImGuiWindowFlags_NoSavedSettings     =    256 # 1 << 8
  ImGuiWindowFlags_NoFocusOnAppearing  =   4096 # 1 << 12
  ImGuiWindowFlags_NoDocking           = 524288 # 1 << 19
  ImGuiWindowFlags_HorizontalScrollbar =   2048 # 1 << 11

  # --- ConfigFlags (subset) ---
  ImGuiConfigFlags_DockingEnable = 128 # 1 << 7

  # --- DockNodeFlags ---
  ImGuiDockNodeFlags_DockSpace           = 1024 # 1 << 10, internal
  ImGuiDockNodeFlags_PassthruCentralNode =    8 # 1 << 3
  ImGuiDockNodeFlags_AutoHideTabBar      =   64 # 1 << 6
  # Internal flag (imgui_internal.h). Hides the dock node's tab bar
  # outright - no fallback triangle. Listed in LocalFlagsTransferMask_,
  # so passing it through DockSpaceOverViewport is supported. We need
  # this rather than AutoHideTabBar because the central node keeps its
  # tab strip even with a single window docked.
  ImGuiDockNodeFlags_NoTabBar = 4096 # 1 << 12

  # --- Direction enum (for BeginViewportSideBar) ---
  ImGuiDir_Up   = 2
  ImGuiDir_Down = 3

  # --- Cond flags ---
  ImGuiCond_Always       = 1
  ImGuiCond_Once         = 2
  ImGuiCond_FirstUseEver = 4

  # --- Style colors (subset; values mirror Dear ImGui's ImGuiCol_ enum) ---
  ImGuiCol_Text          =  0
  ImGuiCol_PopupBg       =  4
  ImGuiCol_Border        =  5
  ImGuiCol_Button        = 22
  ImGuiCol_ButtonHovered = 23
  ImGuiCol_ButtonActive  = 24
  ImGuiCol_Separator     = 28

  # Subset of ImGuiChildFlags. AutoResizeY lets a child window contribute its actual content height
  # to its parent's auto-fit, instead of claiming "fill remaining" which collapses to zero when the
  # parent is itself auto-fitting.
  ImGuiChildFlags_AutoResizeY = 32 # 1 << 5

  # ImGuiFocusedFlags: RootAndChildWindows = ChildWindows | RootWindow, so a focus
  # test on a parent window is also satisfied when one of its child windows is focused.
  ImGuiFocusedFlags_RootAndChildWindows = 3 # (1 << 0) | (1 << 1)
end
