# Spectrum keyboard names → (row, bit) coordinates in the 8x5 matrix.
#
# Used by the headless / scripted-input path that doesn't have host-key
# codes (the GUI's keyboard_map.cr handles that translation separately).
#
# Names are case-insensitive single tokens. The 26 letters use their letter
# (A..Z), digits use the digit (0..9), and the four non-character keys are
# ENTER, SPACE, CAPS (caps-shift), and SYMBOL (symbol-shift).
module Spectrum::Input::Keys
  NAME_TO_COORD = {
    # Row 0: CAPS SHIFT, Z, X, C, V
    "CAPS" => {0, 0}, "Z" => {0, 1}, "X" => {0, 2}, "C" => {0, 3}, "V" => {0, 4},
    # Row 1: A, S, D, F, G
    "A" => {1, 0}, "S" => {1, 1}, "D" => {1, 2}, "F" => {1, 3}, "G" => {1, 4},
    # Row 2: Q, W, E, R, T
    "Q" => {2, 0}, "W" => {2, 1}, "E" => {2, 2}, "R" => {2, 3}, "T" => {2, 4},
    # Row 3: 1, 2, 3, 4, 5
    "1" => {3, 0}, "2" => {3, 1}, "3" => {3, 2}, "4" => {3, 3}, "5" => {3, 4},
    # Row 4: 0, 9, 8, 7, 6
    "0" => {4, 0}, "9" => {4, 1}, "8" => {4, 2}, "7" => {4, 3}, "6" => {4, 4},
    # Row 5: P, O, I, U, Y
    "P" => {5, 0}, "O" => {5, 1}, "I" => {5, 2}, "U" => {5, 3}, "Y" => {5, 4},
    # Row 6: ENTER, L, K, J, H
    "ENTER" => {6, 0}, "L" => {6, 1}, "K" => {6, 2}, "J" => {6, 3}, "H" => {6, 4},
    # Row 7: SPACE, SYMBOL SHIFT, M, N, B
    "SPACE" => {7, 0}, "SYMBOL" => {7, 1}, "M" => {7, 2}, "N" => {7, 3}, "B" => {7, 4},
  }

  # Resolves a name to its (row, bit) coordinates. Names are matched
  # case-insensitively. Returns nil for unknown names.
  def self.lookup(name : String) : Tuple(Int32, Int32)?
    NAME_TO_COORD[name.upcase]?
  end
end
