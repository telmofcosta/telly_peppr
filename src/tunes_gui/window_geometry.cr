require "json"

# Where the window goes: a saved position and size, brought back inside the work
# area of the monitor it is shown on. No GLFW calls, so the rules can be tested.
module TunesGui::WindowGeometry
  record Rect, x : Int32, y : Int32, w : Int32, h : Int32 do
    include JSON::Serializable
  end

  MIN_W = 320
  MIN_H = 240

  # The saved rectangle, shrunk if the work area is smaller than it (never below MIN_W by MIN_H,
  # unless the work area itself is smaller) and moved to lie wholly inside the area. With nothing
  # saved, a window of the default size, or smaller if the area is, centred in the area.
  def self.fit(saved : Rect?, area : Rect, default_w : Int32, default_h : Int32) : Rect
    unless saved
      w = {default_w, area.w}.min
      h = {default_h, area.h}.min
      return Rect.new(area.x + (area.w - w) // 2, area.y + (area.h - h) // 2, w, h)
    end
    w = saved.w.clamp({MIN_W, area.w}.min, area.w)
    h = saved.h.clamp({MIN_H, area.h}.min, area.h)
    Rect.new(saved.x.clamp(area.x, area.x + area.w - w), saved.y.clamp(area.y, area.y + area.h - h), w, h)
  end
end
