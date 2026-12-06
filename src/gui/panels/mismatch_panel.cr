# Machine-mismatch popup: confirm when a snapshot was recorded on a different machine model.

class Gui::ImGuiPanels
  def draw_machine_mismatch_popup : Nil
    if @mismatch_popup_request
      LibImGui.open_popup(Gui::Strings::Windows::MACHINE_MISMATCH, 0)
      @mismatch_popup_request = false
    end

    path = @mismatch_path
    return if path.nil?

    flags = LibImGui::ImGuiWindowFlags_AlwaysAutoResize |
            LibImGui::ImGuiWindowFlags_NoDocking
    if LibImGui.begin_popup_modal(Gui::Strings::Windows::MACHINE_MISMATCH, Pointer(Bool).null, flags)
      target_label = Gui::Strings::Machine.display_name(@mismatch_target)
      ig_text(Gui::Strings::Modals::SNAPSHOT_FOR_FMT % target_label)
      ig_text(File.basename(path))
      LibImGui.spacing
      ig_text(Gui::Strings::Modals::SWITCH_PROMPT)
      LibImGui.spacing

      if LibImGui.button(Gui::Strings::Buttons::SWITCH_LOAD, LibImGui::ImVec2.new(x: px(140), y: 0_f32))
        @machine_switch_request = @mismatch_target
        @browser_load_request = path
        @mismatch_path = nil
        LibImGui.close_current_popup
      end
      LibImGui.same_line(0, px(8))
      if LibImGui.button(Gui::Strings::Buttons::CANCEL, LibImGui::ImVec2.new(x: px(80), y: 0_f32)) ||
         LibImGui.is_key_pressed(LibImGui::ImGuiKey_Escape, false)
        @mismatch_path = nil
        LibImGui.close_current_popup
      end
      LibImGui.end_popup
    end
  end
end
