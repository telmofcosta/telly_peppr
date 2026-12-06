# About window: logo, app name, version, author, and a link to the repo.

class Gui::ImGuiPanels
  ABOUT_LOGO_W = 96_f32

  def draw_about_window(dockspace_id : UInt32) : Nil
    return unless @about_window_open
    place_panel_window_default(dockspace_id)

    flags = panel_appearing_flags | LibImGui::ImGuiWindowFlags_AlwaysAutoResize
    if LibImGui.begin_window(Gui::Strings::Windows::ABOUT, pointerof(@about_window_open), flags)
      draw_about_logo
      ig_text_centered(Gui::Strings::About::NAME)
      ig_text_centered(Gui::Strings::About::VERSION_FMT % TellyPeppr::VERSION)
      ig_text_centered(Gui::Strings::About::AUTHOR)
      LibImGui.spacing
      draw_about_github_link
    end
    LibImGui.end_window
  end

  private def draw_about_logo : Nil
    tex = Gui::MachineImage.logo_texture
    return if tex.nil?

    w = px(ABOUT_LOGO_W)
    h = w * tex.height.to_f32 / tex.width.to_f32
    center_next_item(w)
    tex_ref = LibImGui::ImTextureRef.new(tex_data: Pointer(Void).null, tex_id: tex.id.to_u64)
    LibImGui.image(tex_ref,
      LibImGui::ImVec2.new(x: w, y: h),
      LibImGui::ImVec2.new(x: 0_f32, y: 0_f32),
      LibImGui::ImVec2.new(x: 1_f32, y: 1_f32))
    LibImGui.spacing
  end

  private def draw_about_github_link : Nil
    label = Gui::Strings::About::GITHUB_URL
    text_w = LibImGui.calc_text_size(label.to_unsafe, nil, false, -1_f32).x
    button_w = text_w + px(20)
    center_next_item(button_w)
    if LibImGui.button(label, LibImGui::ImVec2.new(x: button_w, y: 0_f32))
      open_url(label)
    end
  end

  # Shifts the cursor so the next item of `item_w` is horizontally centred
  # within the current content region.
  private def center_next_item(item_w : Float32) : Nil
    offset = (LibImGui.get_content_region_avail.x - item_w) * 0.5_f32
    LibImGui.set_cursor_pos_x(LibImGui.get_cursor_pos_x + (offset > 0 ? offset : 0_f32))
  end

  private def ig_text_centered(str : String) : Nil
    center_next_item(LibImGui.calc_text_size(str.to_unsafe, nil, false, -1_f32).x)
    ig_text(str)
  end

  # Opens `url` in the platform's default browser. A missing opener must not
  # crash the UI.
  private def open_url(url : String) : Nil
    {% if flag?(:darwin) %}
      Process.run("open", [url])
    {% elsif flag?(:windows) %}
      Process.run("cmd", ["/c", "start", "", url])
    {% else %}
      Process.run("xdg-open", [url])
    {% end %}
  rescue ex
    STDERR.puts "open_url failed: #{ex.message}"
  end
end
