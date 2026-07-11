# Custom ImGuiSettingsHandler that persists which Gui::ImGuiPanels
# windows were open across runs. Writes a [ZxPanels][State] section
# into the imgui ini file next to the layout state ImGui already saves.
#
# ImGui copies the handler struct into its internal vector at
# AddSettingsHandler time, so the local ImGuiSettingsHandler value can
# go out of scope after registration. The proc constants and the
# TYPE_NAME string literal live for the whole program, so the function
# pointers and TypeName the C side keeps remain valid.

require "./bindings/imgui"
require "./panels/panels"

module Gui::ImGuiSettingsHandler
  TYPE_NAME = "ZxPanels"

  @@panels : Gui::ImGuiPanels?

  # Non-null sentinel - ImGui only calls ReadLineFn when ReadOpenFn returns non-null. We don't need
  # a real per-entry struct (there's only ever one [ZxPanels][State] entry), so any non-null pointer
  # works.
  READ_OPEN = ->(_ctx : Void*, _h : LibImGui::ImGuiSettingsHandler*, _name : UInt8*) {
    Pointer(Void).new(1_u64)
  }

  READ_LINE = ->(_ctx : Void*, _h : LibImGui::ImGuiSettingsHandler*, _entry : Void*, line : UInt8*) {
    if panels = @@panels
      str = String.new(line)
      if eq = str.index('=')
        panels.restore_panel_state(str[0...eq], str[(eq + 1)..])
      end
    end
    nil
  }

  WRITE_ALL = ->(_ctx : Void*, _h : LibImGui::ImGuiSettingsHandler*, out_buf : Void*) {
    if panels = @@panels
      body = String.build do |io|
        io << '[' << TYPE_NAME << "][State]\n"
        panels.write_panel_state(io)
      end
      LibImGui.text_buffer_append(out_buf, body.to_unsafe, Pointer(UInt8).null)
    end
    nil
  }

  def self.register(panels : Gui::ImGuiPanels) : Nil
    @@panels = panels

    handler = LibImGui::ImGuiSettingsHandler.new
    handler.type_name = TYPE_NAME.to_unsafe
    handler.type_hash = LibImGui.im_hash_str(
      TYPE_NAME.to_unsafe, TYPE_NAME.bytesize.to_u64, 0_u32)
    handler.read_open_fn = READ_OPEN
    handler.read_line_fn = READ_LINE
    handler.write_all_fn = WRITE_ALL

    LibImGui.add_settings_handler(pointerof(handler))
  end
end
