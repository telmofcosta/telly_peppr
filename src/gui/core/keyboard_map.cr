# GLFW key code → ZX Spectrum keyboard matrix mapping.
#
# The Spectrum keyboard is an 8x5 matrix read through port 0xFE:
#   Row 0: CAPS SHIFT, Z, X, C, V
#   Row 1: A, S, D, F, G
#   Row 2: Q, W, E, R, T
#   Row 3: 1, 2, 3, 4, 5
#   Row 4: 0, 9, 8, 7, 6
#   Row 5: P, O, I, U, Y
#   Row 6: ENTER, L, K, J, H
#   Row 7: SPACE, SYMBOL SHIFT, M, N, B
#
# Each entry maps a GLFW key code to one or more {row, bit} matrix
# positions. Multi-position entries reproduce the CAPS SHIFT + N combos
# that the +2/+3 keyboard ROM produces for its dedicated DELETE and
# cursor keys (these aren't separate matrix lines on real hardware).

module Gui::KeyboardMap
  alias MatrixPos = Tuple(Int32, Int32)

  CAPS = {0, 0}

  KEYMAP = {
    # Row 0
    LibGLFW::KEY_LEFT_SHIFT  => [{0, 0}], # CAPS SHIFT
    LibGLFW::KEY_RIGHT_SHIFT => [{0, 0}], # CAPS SHIFT (alt)
    LibGLFW::KEY_Z           => [{0, 1}],
    LibGLFW::KEY_X           => [{0, 2}],
    LibGLFW::KEY_C           => [{0, 3}],
    LibGLFW::KEY_V           => [{0, 4}],
    # Row 1
    LibGLFW::KEY_A => [{1, 0}],
    LibGLFW::KEY_S => [{1, 1}],
    LibGLFW::KEY_D => [{1, 2}],
    LibGLFW::KEY_F => [{1, 3}],
    LibGLFW::KEY_G => [{1, 4}],
    # Row 2
    LibGLFW::KEY_Q => [{2, 0}],
    LibGLFW::KEY_W => [{2, 1}],
    LibGLFW::KEY_E => [{2, 2}],
    LibGLFW::KEY_R => [{2, 3}],
    LibGLFW::KEY_T => [{2, 4}],
    # Row 3
    LibGLFW::KEY_1 => [{3, 0}],
    LibGLFW::KEY_2 => [{3, 1}],
    LibGLFW::KEY_3 => [{3, 2}],
    LibGLFW::KEY_4 => [{3, 3}],
    LibGLFW::KEY_5 => [{3, 4}],
    # Row 4
    LibGLFW::KEY_0 => [{4, 0}],
    LibGLFW::KEY_9 => [{4, 1}],
    LibGLFW::KEY_8 => [{4, 2}],
    LibGLFW::KEY_7 => [{4, 3}],
    LibGLFW::KEY_6 => [{4, 4}],
    # Row 5
    LibGLFW::KEY_P => [{5, 0}],
    LibGLFW::KEY_O => [{5, 1}],
    LibGLFW::KEY_I => [{5, 2}],
    LibGLFW::KEY_U => [{5, 3}],
    LibGLFW::KEY_Y => [{5, 4}],
    # Row 6
    LibGLFW::KEY_ENTER => [{6, 0}],
    LibGLFW::KEY_L     => [{6, 1}],
    LibGLFW::KEY_K     => [{6, 2}],
    LibGLFW::KEY_J     => [{6, 3}],
    LibGLFW::KEY_H     => [{6, 4}],
    # Row 7
    LibGLFW::KEY_SPACE         => [{7, 0}],
    LibGLFW::KEY_LEFT_CONTROL  => [{7, 1}], # SYMBOL SHIFT
    LibGLFW::KEY_RIGHT_CONTROL => [{7, 1}], # SYMBOL SHIFT (alt)
    LibGLFW::KEY_M             => [{7, 2}],
    LibGLFW::KEY_N             => [{7, 3}],
    LibGLFW::KEY_B             => [{7, 4}],

    # CAPS SHIFT + N combos. The +2/+3 keyboard had these as dedicated keys; on 48K/128K users had
    # to type the combo by hand. Mapping them on all models makes BASIC editing tolerable.
    LibGLFW::KEY_BACKSPACE => [CAPS, {4, 0}], # DELETE  = CAPS + 0
    LibGLFW::KEY_LEFT      => [CAPS, {3, 4}], # LEFT    = CAPS + 5
    LibGLFW::KEY_DOWN      => [CAPS, {4, 4}], # DOWN    = CAPS + 6
    LibGLFW::KEY_UP        => [CAPS, {4, 3}], # UP      = CAPS + 7
    LibGLFW::KEY_RIGHT     => [CAPS, {4, 2}], # RIGHT   = CAPS + 8
  }
end
