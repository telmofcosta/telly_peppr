# Machine window: model selector + Hard Reset + machine illustration.

class Gui::ImGuiPanels
  MACHINE_IMAGE_MAX_W = 480_f32

  # ameba:disable Metrics/CyclomaticComplexity
  def draw_machine_window(emu : Api::TellyPeppr, dockspace_id : UInt32) : Nil
    return unless @machine_window_open
    place_panel_window_default(dockspace_id)

    if LibImGui.begin_window(Gui::Strings::Windows::MACHINE, pointerof(@machine_window_open), panel_appearing_flags)
      fit_if_focused(PANEL_DEFAULT_W, PANEL_DEFAULT_H)
      draw_fit_context_menu
      ig_text(Gui::Strings::Labels::MACHINE)
      if @machine_switch_request.nil?
        @machine_index = case emu.model
                         when "128k"     then 1
                         when "+2"       then 2
                         when "+2A"      then 3
                         when "+3"       then 4
                         when "pentagon" then 5
                         when "zxpoly"   then 6
                         else                 0
                         end
      end
      if LibImGui.combo("##machine", pointerof(@machine_index),
           Gui::Strings::Machine::PANEL_COMBO, -1)
        desired = case @machine_index
                  when 1 then "128k"
                  when 2 then "+2"
                  when 3 then "+2A"
                  when 4 then "+3"
                  when 5 then "pentagon"
                  when 6 then "zxpoly"
                  else        "48k"
                  end
        @machine_switch_request = desired if desired != emu.model
      end
      LibImGui.same_line(0, px(8))
      reset_size = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
      @machine_switch_request = emu.model if LibImGui.button(Gui::Strings::Buttons::HARD_RESET, reset_size)
      LibImGui.same_line(0, px(8))
      LibImGui.begin_disabled(!emu.nmi_available?)
      emu.nmi if LibImGui.button(Gui::Strings::Buttons::NMI, reset_size)
      LibImGui.end_disabled

      draw_machine_illustration(emu.model)
    end
    LibImGui.end_window
  end

  private def draw_machine_illustration(model : String) : Nil
    tex = Gui::MachineImage.texture_for(model)
    return if tex.nil?

    LibImGui.spacing
    avail_w = LibImGui.get_content_region_avail.x
    w = {avail_w, px(MACHINE_IMAGE_MAX_W)}.min
    return if w <= 0
    h = w * tex.height.to_f32 / tex.width.to_f32

    tex_ref = LibImGui::ImTextureRef.new(
      tex_data: Pointer(Void).null,
      tex_id: tex.id.to_u64)
    LibImGui.image(tex_ref,
      LibImGui::ImVec2.new(x: w, y: h),
      LibImGui::ImVec2.new(x: 0_f32, y: 0_f32),
      LibImGui::ImVec2.new(x: 1_f32, y: 1_f32))
  end
end
