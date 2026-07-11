# ZX Spectrum joystick subsystem.
#
# Translates a single host-side input snapshot (D-pad + fire) into the
# emulated joysticks the user has enabled. Multiple interface types can be
# active simultaneously: each enabled driver updates its own output state
# per frame.
#
# Three families:
#
#   - Kempston: own port (0x1F, A5-low decoding). Active-high bits stored
#     in ULA48K#kempston_state and returned on read.
#   - Sinclair 1 / 2: inject into the keyboard matrix via a dedicated
#     "joystick keyboard" mask owned by the ULA (joy_key_down/joy_key_up).
#     ULA reads AND the regular keyboard mask with this one so physical
#     key presses and joystick injection compose without interfering.
#   - Cursor (Protek/AGF): same matrix-injection mechanism, different keys.
module Spectrum::Input
  class Joystick
    enum Type
      Kempston
      Sinclair1
      Sinclair2
      Cursor
    end

    struct HostInput
      property? up : Bool = false
      property? down : Bool = false
      property? left : Bool = false
      property? right : Bool = false
      property? fire : Bool = false

      def initialize(@up = false, @down = false, @left = false, @right = false, @fire = false)
      end

      def any? : Bool
        @up || @down || @left || @right || @fire
      end
    end

    # Kempston port bits (active-high). Layout: R/L/D/U/F in bits 0..4, bits 5..7 always zero.
    KEMPSTON_RIGHT = 0x01_u8
    KEMPSTON_LEFT  = 0x02_u8
    KEMPSTON_DOWN  = 0x04_u8
    KEMPSTON_UP    = 0x08_u8
    KEMPSTON_FIRE  = 0x10_u8

    # Keyboard-matrix coordinates for each direction/fire on each
    # interface that injects into the matrix.
    #
    # Sinclair 1 = keys 6/7/9/8/0 (left/right/up/down/fire), row 4.
    # Sinclair 2 = keys 1/2/4/3/5 (left/right/up/down/fire), row 3.
    # Cursor     = keys 5/8/7/6/0 (left/right/up/down/fire); the four
    #              directions also co-press Caps Shift (row 0, bit 0).
    SINCLAIR1 = {
      left:  {4, 4}, # "6"
      right: {4, 3}, # "7"
      up:    {4, 1}, # "9"
      down:  {4, 2}, # "8"
      fire:  {4, 0}, # "0"
    }

    SINCLAIR2 = {
      left:  {3, 0}, # "1"
      right: {3, 1}, # "2"
      up:    {3, 3}, # "4"
      down:  {3, 2}, # "3"
      fire:  {3, 4}, # "5"
    }

    CURSOR = {
      left:  {3, 4}, # "5"
      right: {4, 2}, # "8"
      up:    {4, 3}, # "7"
      down:  {4, 4}, # "6"
      fire:  {4, 0}, # "0"
    }

    CAPS_SHIFT = {0, 0}

    @ula : Spectrum::ULA::ULA48K

    # Tracks the previous frame's effective per-key holds so we know which matrix bits to release
    # when the host input or enabled-type set changes. Indexed by (row, bit). Counts > 0 mean "hold"
    # - multiple active types can press the same matrix bit (e.g., Sinclair-1 down and Cursor down
    # both map to row 4 bit 4 in a hypothetical overlap).
    @held : Hash({Int32, Int32}, Int32) = {} of {Int32, Int32} => Int32

    # Currently enabled interface types. The set is small (≤4) so an Array
    # is cheaper to iterate than a Set.
    getter enabled : Array(Type) = [Type::Kempston]

    def enabled=(types : Array(Type)) : Array(Type)
      @enabled = types
      @ula.kempston_enabled = types.includes?(Type::Kempston)
      types
    end

    # Last host input applied. Cached so external code (the GUI panel,
    # specs) can read what's currently being driven.
    getter host : HostInput = HostInput.new

    def initialize(@ula : Spectrum::ULA::ULA48K)
      @ula.kempston_enabled = @enabled.includes?(Type::Kempston)
    end

    # Replaces the current host input snapshot and recomputes all enabled drivers' outputs. Called
    # once per host frame from the GUI, or directly by escript / tests.
    # ameba:disable Metrics/CyclomaticComplexity
    def update(host : HostInput) : Nil
      @host = host
      kempston = 0_u8
      kempston |= KEMPSTON_LEFT if host.left?
      kempston |= KEMPSTON_RIGHT if host.right?
      kempston |= KEMPSTON_UP if host.up?
      kempston |= KEMPSTON_DOWN if host.down?
      kempston |= KEMPSTON_FIRE if host.fire?

      next_held = {} of {Int32, Int32} => Int32

      if @enabled.includes?(Type::Sinclair1)
        accumulate_matrix(next_held, SINCLAIR1, host)
      end
      if @enabled.includes?(Type::Sinclair2)
        accumulate_matrix(next_held, SINCLAIR2, host)
      end
      if @enabled.includes?(Type::Cursor)
        accumulate_matrix(next_held, CURSOR, host)
        if host.up? || host.down? || host.left? || host.right?
          next_held[CAPS_SHIFT] = (next_held[CAPS_SHIFT]? || 0) + 1
        end
      end

      apply_matrix_diff(next_held)

      # Kempston-bound bits leave the matrix untouched. The ULA always holds a Kempston byte - when
      # Kempston isn't enabled, we just keep it zero so the port read returns "nothing held".
      @ula.kempston_state = @enabled.includes?(Type::Kempston) ? kempston : 0_u8
    end

    # Convenience: returns true if at least one keyboard-injecting type
    # is enabled. Used by the GUI to warn that joystick events might
    # appear as keypresses in BASIC.
    def injects_keys? : Bool
      @enabled.includes?(Type::Sinclair1) ||
        @enabled.includes?(Type::Sinclair2) ||
        @enabled.includes?(Type::Cursor)
    end

    # Stops driving any matrix bits. Called when the subsystem is being disabled (e.g., GUI clears
    # all types) so leftover joystick presses don't stick.
    def release_all : Nil
      apply_matrix_diff({} of {Int32, Int32} => Int32)
      @ula.kempston_state = 0_u8
      @host = HostInput.new
    end

    # ameba:disable Metrics/CyclomaticComplexity
    private def accumulate_matrix(into : Hash({Int32, Int32}, Int32),
                                  table : NamedTuple, host : HostInput) : Nil
      if host.left?
        coord = table[:left]
        into[coord] = (into[coord]? || 0) + 1
      end
      if host.right?
        coord = table[:right]
        into[coord] = (into[coord]? || 0) + 1
      end
      if host.up?
        coord = table[:up]
        into[coord] = (into[coord]? || 0) + 1
      end
      if host.down?
        coord = table[:down]
        into[coord] = (into[coord]? || 0) + 1
      end
      if host.fire?
        coord = table[:fire]
        into[coord] = (into[coord]? || 0) + 1
      end
    end

    # Releases bits in @held that aren't in next_held; presses bits that newly appear. Counts are
    # tracked but the ULA only sees a binary press/release per coord - multiple sources mapping to
    # the same key just keep it held longer.
    private def apply_matrix_diff(next_held : Hash({Int32, Int32}, Int32)) : Nil
      @held.each_key do |coord|
        unless next_held.has_key?(coord)
          @ula.joy_key_up(coord[0], coord[1])
        end
      end
      next_held.each_key do |coord|
        unless @held.has_key?(coord)
          @ula.joy_key_down(coord[0], coord[1])
        end
      end
      @held = next_held
    end
  end
end
