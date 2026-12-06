require "../bindings/imgui"
require "./strings"

# The size of the interface of both programs: text, ImGui's own spacing, and the fixed sizes in our
# code (`px`). It follows the scaling the OS sets for the display the window is on, unless the user picks
# a size in the View menu.
#
# On macOS the OS draws the window at the display's scale already (GLFW works in points), so following
# the display means 100% there; the GLFW backend of ImGui returns a scale of 1 on macOS for that reason.
module Gui::UiScale
  # The sizes the View menu offers, in percent.
  CHOICES = [100, 125, 150, 175, 200]

  @@scale = 1.0_f32
  @@display = 1.0_f32
  @@applied : Float32? = nil

  # A size saved as text: one of CHOICES, or nil (follow the display) for anything else.
  def self.parse(text : String) : Int32?
    text.to_i?.try { |percent| percent if CHOICES.includes?(percent) }
  end

  # The scale in use, 1.0 for 100%.
  def self.scale : Float32
    @@scale
  end

  # *size*, a size at 100%, at the scale in use.
  def self.px(size : Float32) : Float32
    (size * @@scale).round
  end

  # Call before each frame, before `LibImGui.new_frame`. *percent* is the size the user picked, or nil to
  # follow the display. The style is rebuilt only when the scale changes, as when the window moves to a
  # display with another scale.
  def self.update(window : Void*, percent : Int32?) : Nil
    @@display = LibImGui.impl_glfw_get_content_scale_for_window(window)
    @@scale = percent ? percent / 100_f32 : @@display
    return if @@applied == @@scale
    LibImGui.telly_style_scale(@@scale)
    @@applied = @@scale
  end

  # The "Text size" submenu: follow the display, or one of CHOICES. Returns the choice after this frame.
  def self.menu(percent : Int32?) : Int32?
    return percent unless LibImGui.begin_menu(Gui::Strings::Menus::TEXT_SIZE, true)
    follow = "#{Gui::Strings::Menus::FOLLOW_DISPLAY} (#{(@@display * 100).round.to_i}%)"
    percent = nil if LibImGui.menu_item(follow, nil, percent.nil?, true)
    LibImGui.separator
    CHOICES.each do |choice|
      percent = choice if LibImGui.menu_item("#{choice}%", nil, percent == choice, true)
    end
    LibImGui.end_menu
    percent
  end
end
