# Display management: window geometry, fullscreen toggling, monitor enumeration.
#
# Restores the window to the saved per-monitor position/size on startup, toggles
# fullscreen on the window's current monitor, and provides stable monitor keys for
# multi-monitor config persistence.

class Gui::App
  # Position and size the GLFW window according to the saved per-monitor geometry. If the monitor
  # the user was last on is no longer connected (or there's no saved config), fall back to a
  # centered default on the primary monitor. Geometry is clamped to the chosen monitor's workarea so
  # a resolution change doesn't put the titlebar off-screen.
  private def restore_window_geometry : Nil
    mon = pick_monitor_for_key(@config.last_monitor)
    wa_x, wa_y, wa_w, wa_h = monitor_workarea(mon)
    geom = @config.monitors[@config.last_monitor]? ||
           default_geom_for_workarea(wa_x, wa_y, wa_w, wa_h)

    w = geom.w.clamp(320, wa_w)
    h = geom.h.clamp(240, wa_h)
    x = geom.x.clamp(wa_x, wa_x + wa_w - w)
    y = geom.y.clamp(wa_y, wa_y + wa_h - h)

    LibGLFW.set_window_pos(@window, x, y)
    LibGLFW.set_window_size(@window, w, h)
    @windowed_x = x
    @windowed_y = y
    @windowed_w = w
    @windowed_h = h
  end

  private def toggle_fullscreen : Nil
    @fullscreen = !@fullscreen
    if @fullscreen
      # Save windowed geometry so we can restore it later.
      LibGLFW.get_window_pos(@window, pointerof(@windowed_x), pointerof(@windowed_y))
      LibGLFW.get_window_size(@window, pointerof(@windowed_w), pointerof(@windowed_h))
      # Fullscreen on the monitor the window is currently sitting on, so
      # users with multi-monitor setups don't get yanked to the primary.
      monitor = monitor_for_window_center
      mode = LibGLFW.get_video_mode(monitor)
      LibGLFW.set_window_monitor(@window, monitor, 0, 0,
        mode.value.width, mode.value.height, mode.value.refresh_rate)
    else
      LibGLFW.set_window_monitor(@window, Pointer(Void).null,
        @windowed_x, @windowed_y, @windowed_w, @windowed_h, 0)
    end
  end

  # Returns the monitor whose work area contains the window's center
  # point, or the primary monitor if none matches (e.g. window offscreen).
  private def monitor_for_window_center : Void*
    if @fullscreen
      cx = @windowed_x + @windowed_w // 2
      cy = @windowed_y + @windowed_h // 2
    else
      wx = 0
      wy = 0
      ww = 0
      wh = 0
      LibGLFW.get_window_pos(@window, pointerof(wx), pointerof(wy))
      LibGLFW.get_window_size(@window, pointerof(ww), pointerof(wh))
      cx = wx + ww // 2
      cy = wy + wh // 2
    end
    each_monitor do |mon|
      wa_x, wa_y, wa_w, wa_h = monitor_workarea(mon)
      if cx >= wa_x && cx < wa_x + wa_w && cy >= wa_y && cy < wa_y + wa_h
        return mon
      end
    end
    LibGLFW.get_primary_monitor
  end

  # Walks the live GLFW monitor list, yielding each handle. Used to match the saved monitor key on
  # startup and to locate the window's current monitor on shutdown.
  private def each_monitor(& : Void* ->) : Nil
    count = 0
    arr = LibGLFW.get_monitors(pointerof(count))
    return if arr.null? || count <= 0
    count.times { |i| yield arr[i] }
  end

  # Stable identifier for a monitor. Name alone collides on multi-identical-monitor setups;
  # appending physical size in mm disambiguates without relying on connector order, which can vary
  # between sessions.
  private def monitor_key(mon : Void*) : String
    name_ptr = LibGLFW.get_monitor_name(mon)
    name = name_ptr.null? ? "Unknown" : String.new(name_ptr)
    mm_w = 0
    mm_h = 0
    LibGLFW.get_monitor_physical_size(mon, pointerof(mm_w), pointerof(mm_h))
    "#{name} #{mm_w}x#{mm_h}"
  end

  private def monitor_workarea(mon : Void*) : Tuple(Int32, Int32, Int32, Int32)
    x = 0
    y = 0
    w = 0
    h = 0
    LibGLFW.get_monitor_workarea(mon, pointerof(x), pointerof(y), pointerof(w), pointerof(h))
    {x, y, w, h}
  end

  private def pick_monitor_for_key(key : String) : Void*
    return LibGLFW.get_primary_monitor if key.empty?
    each_monitor do |mon|
      return mon if monitor_key(mon) == key
    end
    LibGLFW.get_primary_monitor
  end

  private def default_geom_for_workarea(wa_x : Int32, wa_y : Int32,
                                        wa_w : Int32, wa_h : Int32) : Config::Settings::MonitorGeom
    w = wa_w < INITIAL_PX_W ? wa_w : INITIAL_PX_W
    h = wa_h < INITIAL_PX_H ? wa_h : INITIAL_PX_H
    x = wa_x + (wa_w - w) // 2
    y = wa_y + (wa_h - h) // 2
    Config::Settings::MonitorGeom.new(x, y, w, h)
  end
end
