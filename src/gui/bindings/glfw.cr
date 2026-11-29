# Minimal GLFW 3.x FFI for the GLFW + miniaudio spike.
#
# Only the symbols needed by tools/spike_glfw.cr are bound. Full-port
# bindings will be expanded later; this is exploratory.
# MSYS2 names the Windows library glfw3 (libglfw3.dll.a, glfw3.dll).
{% if flag?(:windows) %}
  @[Link(ldflags: "-lglfw3")]
{% else %}
  @[Link(ldflags: "-lglfw")]
{% end %}
lib LibGLFW
  CLIENT_API            = 0x00022001
  CONTEXT_VERSION_MAJOR = 0x00022002
  CONTEXT_VERSION_MINOR = 0x00022003
  OPENGL_PROFILE        = 0x00022008
  OPENGL_FORWARD_COMPAT = 0x00022006
  OPENGL_CORE_PROFILE   = 0x00032001
  OPENGL_API            = 0x00030001

  TRUE  = 1
  FALSE = 0

  # --- Key actions ---
  RELEASE = 0
  PRESS   = 1
  REPEAT  = 2

  # --- Keys ---GLFW key codes are USB HID-style constants. Numbers and letters use uppercase-ASCII
  # values (`KEY_A = 65`).
  KEY_SPACE = 32

  KEY_0 = 48
  KEY_1 = 49
  KEY_2 = 50
  KEY_3 = 51
  KEY_4 = 52
  KEY_5 = 53
  KEY_6 = 54
  KEY_7 = 55
  KEY_8 = 56
  KEY_9 = 57

  KEY_A = 65
  KEY_B = 66
  KEY_C = 67
  KEY_D = 68
  KEY_E = 69
  KEY_F = 70
  KEY_G = 71
  KEY_H = 72
  KEY_I = 73
  KEY_J = 74
  KEY_K = 75
  KEY_L = 76
  KEY_M = 77
  KEY_N = 78
  KEY_O = 79
  KEY_P = 80
  KEY_Q = 81
  KEY_R = 82
  KEY_S = 83
  KEY_T = 84
  KEY_U = 85
  KEY_V = 86
  KEY_W = 87
  KEY_X = 88
  KEY_Y = 89
  KEY_Z = 90

  KEY_ESCAPE    = 256
  KEY_ENTER     = 257
  KEY_BACKSPACE = 259
  KEY_RIGHT     = 262
  KEY_LEFT      = 263
  KEY_DOWN      = 264
  KEY_UP        = 265

  KEY_F1  = 290
  KEY_F2  = 291
  KEY_F3  = 292
  KEY_F4  = 293
  KEY_F5  = 294
  KEY_F6  = 295
  KEY_F7  = 296
  KEY_F8  = 297
  KEY_F9  = 298
  KEY_F10 = 299
  KEY_F11 = 300
  KEY_F12 = 301

  KEY_LEFT_SHIFT    = 340
  KEY_LEFT_CONTROL  = 341
  KEY_RIGHT_SHIFT   = 344
  KEY_RIGHT_CONTROL = 345

  fun init = glfwInit : Int32
  fun terminate = glfwTerminate : Void
  fun window_hint = glfwWindowHint(hint : Int32, value : Int32) : Void
  fun create_window = glfwCreateWindow(width : Int32, height : Int32, title : UInt8*,
                                       monitor : Void*, share : Void*) : Void*
  fun destroy_window = glfwDestroyWindow(window : Void*) : Void
  fun make_context_current = glfwMakeContextCurrent(window : Void*) : Void
  fun swap_interval = glfwSwapInterval(interval : Int32) : Void
  fun swap_buffers = glfwSwapBuffers(window : Void*) : Void
  fun poll_events = glfwPollEvents : Void
  fun window_should_close = glfwWindowShouldClose(window : Void*) : Int32
  fun set_window_should_close = glfwSetWindowShouldClose(window : Void*, value : Int32) : Void
  fun set_window_title = glfwSetWindowTitle(window : Void*, title : UInt8*) : Void
  fun set_window_size = glfwSetWindowSize(window : Void*, w : Int32, h : Int32) : Void
  fun get_window_size = glfwGetWindowSize(window : Void*, w : Int32*, h : Int32*) : Void
  fun set_window_pos = glfwSetWindowPos(window : Void*, x : Int32, y : Int32) : Void
  fun get_window_pos = glfwGetWindowPos(window : Void*, x : Int32*, y : Int32*) : Void
  fun get_framebuffer_size = glfwGetFramebufferSize(window : Void*, w : Int32*, h : Int32*) : Void
  # Window refresh callback. GLFW invokes it when the window content needs
  # redrawing - crucially, this fires *during* a live resize (when the OS modal
  # loop blocks poll_events), letting us redraw at the new size instead of the
  # window server stretching the last frame. Set to nil to clear.
  fun set_window_refresh_callback = glfwSetWindowRefreshCallback(
    window : Void*,
    callback : (Void* ->),
  ) : (Void* ->)
  fun set_window_monitor = glfwSetWindowMonitor(window : Void*, monitor : Void*,
                                                xpos : Int32, ypos : Int32, width : Int32, height : Int32,
                                                refresh_rate : Int32) : Void
  fun get_primary_monitor = glfwGetPrimaryMonitor : Void*
  fun get_monitors = glfwGetMonitors(count : Int32*) : Void**
  fun get_monitor_name = glfwGetMonitorName(monitor : Void*) : UInt8*
  fun get_monitor_physical_size = glfwGetMonitorPhysicalSize(monitor : Void*,
                                                             widthMM : Int32*, heightMM : Int32*) : Void
  fun get_monitor_pos = glfwGetMonitorPos(monitor : Void*, xpos : Int32*, ypos : Int32*) : Void
  fun get_monitor_workarea = glfwGetMonitorWorkarea(monitor : Void*,
                                                    xpos : Int32*, ypos : Int32*,
                                                    width : Int32*, height : Int32*) : Void
  fun get_video_mode = glfwGetVideoMode(monitor : Void*) : VidMode*
  fun get_proc_address = glfwGetProcAddress(name : UInt8*) : Void*
  fun get_time = glfwGetTime : Float64
  fun get_error = glfwGetError(description : UInt8**) : Int32

  struct VidMode
    width : Int32
    height : Int32
    red_bits : Int32
    green_bits : Int32
    blue_bits : Int32
    refresh_rate : Int32
  end

  # --- Input ---Polled state. Returns PRESS or RELEASE (REPEAT only via callback).
  fun get_key = glfwGetKey(window : Void*, key : Int32) : Int32

  # Human-readable name of a printable key (layout-dependent), or NULL for
  # non-printable keys (arrows, function keys, ...). scancode 0 = look up by key.
  fun get_key_name = glfwGetKeyName(key : Int32, scancode : Int32) : UInt8*

  # --- Joystick / gamepad ---
  #
  # GLFW exposes up to 16 joystick slots (JOYSTICK_1..JOYSTICK_16). Each
  # slot may or may not have a device connected; presence is checked with
  # `glfwJoystickPresent`. The "gamepad" API on top of that maps a
  # device's raw axes/buttons to a canonical Xbox-style layout when GLFW
  # has a matching SDL_GameControllerDB entry - which is what we want for
  # uniform D-pad + face button handling across pads.
  JOYSTICK_1   =          0
  JOYSTICK_16  =         15
  CONNECTED    = 0x00040001
  DISCONNECTED = 0x00040002

  # Gamepad button indices (GLFW_GAMEPAD_BUTTON_*).
  GAMEPAD_BUTTON_A          =  0
  GAMEPAD_BUTTON_B          =  1
  GAMEPAD_BUTTON_X          =  2
  GAMEPAD_BUTTON_Y          =  3
  GAMEPAD_BUTTON_DPAD_UP    = 11
  GAMEPAD_BUTTON_DPAD_RIGHT = 12
  GAMEPAD_BUTTON_DPAD_DOWN  = 13
  GAMEPAD_BUTTON_DPAD_LEFT  = 14

  # Gamepad axis indices (GLFW_GAMEPAD_AXIS_*). Axes are -1.0..+1.0.
  GAMEPAD_AXIS_LEFT_X  = 0
  GAMEPAD_AXIS_LEFT_Y  = 1
  GAMEPAD_AXIS_RIGHT_X = 2
  GAMEPAD_AXIS_RIGHT_Y = 3

  # Canonical GLFW gamepad state: 15 button states (PRESS/RELEASE) plus 6 axis values. Layout
  # matches the C struct exactly; passed by pointer to glfwGetGamepadState.
  struct GamepadState
    buttons : UInt8[15]
    axes : Float32[6]
  end

  # Drag-and-drop file callback. Fires once per drop with `count` paths
  # and a `paths` array of C strings owned by GLFW (do not free; copy if
  # retained past the callback). Set to nil to clear.
  fun set_drop_callback = glfwSetDropCallback(
    window : Void*,
    callback : (Void*, Int32, UInt8** ->),
  ) : (Void*, Int32, UInt8** ->)

  fun joystick_present = glfwJoystickPresent(jid : Int32) : Int32
  fun joystick_is_gamepad = glfwJoystickIsGamepad(jid : Int32) : Int32
  fun get_gamepad_state = glfwGetGamepadState(jid : Int32, state : GamepadState*) : Int32
  fun get_gamepad_name = glfwGetGamepadName(jid : Int32) : UInt8*
  fun get_joystick_name = glfwGetJoystickName(jid : Int32) : UInt8*
  fun set_joystick_callback = glfwSetJoystickCallback(
    callback : (Int32, Int32 ->),
  ) : (Int32, Int32 ->)
end
