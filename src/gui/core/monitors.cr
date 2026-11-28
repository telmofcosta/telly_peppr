require "../bindings/glfw"

# The monitors GLFW reports, for placing and remembering a window.
module Gui::Monitors
  # Yields each connected monitor.
  def self.each(& : Void* ->) : Nil
    count = 0
    list = LibGLFW.get_monitors(pointerof(count))
    return if list.null? || count <= 0
    count.times { |index| yield list[index] }
  end

  # Stable name for a monitor. The name alone is the same for two identical monitors, so the
  # physical size in mm is added; the connector order is not used because it can change between
  # sessions.
  def self.key(monitor : Void*) : String
    name_ptr = LibGLFW.get_monitor_name(monitor)
    name = name_ptr.null? ? "Unknown" : String.new(name_ptr)
    mm_w = 0
    mm_h = 0
    LibGLFW.get_monitor_physical_size(monitor, pointerof(mm_w), pointerof(mm_h))
    "#{name} #{mm_w}x#{mm_h}"
  end

  # The screen area a window can use, without menu bar and dock: x, y, width, height.
  def self.work_area(monitor : Void*) : {Int32, Int32, Int32, Int32}
    x = 0
    y = 0
    w = 0
    h = 0
    LibGLFW.get_monitor_workarea(monitor, pointerof(x), pointerof(y), pointerof(w), pointerof(h))
    {x, y, w, h}
  end

  # The monitor with this key, or the primary one when there is none (or *key* is empty).
  def self.for_key(key : String) : Void*
    unless key.empty?
      each { |monitor| return monitor if key(monitor) == key }
    end
    LibGLFW.get_primary_monitor
  end

  # The monitor whose work area holds the centre of the window, or the primary monitor when the
  # window is off every screen.
  def self.for_window(window : Void*) : Void*
    x = 0
    y = 0
    w = 0
    h = 0
    LibGLFW.get_window_pos(window, pointerof(x), pointerof(y))
    LibGLFW.get_window_size(window, pointerof(w), pointerof(h))
    centre_x = x + w // 2
    centre_y = y + h // 2
    each do |monitor|
      area_x, area_y, area_w, area_h = work_area(monitor)
      if centre_x >= area_x && centre_x < area_x + area_w && centre_y >= area_y && centre_y < area_y + area_h
        return monitor
      end
    end
    LibGLFW.get_primary_monitor
  end
end
