# ZX Spectrum ULA (Uncommitted Logic Array) emulation.
#
# The ULA is the custom gate array that handles all I/O in the 48K Spectrum:
#   - Screen rendering: reads the display file (0x4000-0x57FF) and attributes
#     (0x5800-0x5AFF) from RAM, producing a 256x192 RGB framebuffer.
#   - Keyboard input: 8x5 matrix read through port 0xFE (active low).
#   - Border color and beeper: written through port 0xFE.
#   - Flash timing: toggles ink/paper on flash-attributed cells every 16 frames.
#
# The ULA implements `Z80::IOBus` so it can be wired directly to the CPU:
#
#   memory = Spectrum::Memory::Memory48K.from_rom("assets/resources/roms/spectrum/48.rom")
#   ula = Spectrum::ULA::ULA48K.new(memory)
#   cpu = Z80::CPU.new(memory: memory, io: ula)
#   ula.cpu = cpu  # enable beeper audio timing
#
class Spectrum::ULA::ULA48K < Z80::IOBus
  # Inner display area dimensions in pixels.
  SCREEN_WIDTH  = 256
  SCREEN_HEIGHT = 192

  # Display file base address (6144 bytes of pixel data).
  DISPLAY_START = 0x4000_u16

  # Attribute file base address (768 bytes of color data).
  ATTR_START = 0x5800_u16

  # Number of frames between flash state toggles (16 frames ≈ 0.32s at 50Hz).
  FLASH_TOGGLE_FRAMES = 16

  # Number of keyboard half-rows in the 8x5 matrix.
  KEYBOARD_ROWS = 8

  # Spectrum 48K CPU clock speed in Hz (3.5 MHz).
  CLOCK_HZ = 3_500_000

  # 48K frame timing constants (class-level, used by external code).
  TSTATES_PER_FRAME = 69888
  TSTATES_PER_LINE  =   224

  # Machine-specific timing. These getters return 48K values by default;
  # ULA128K overrides them with 128K timing (228 T-states/line, 70908/frame).
  # Used by render_up_to_tstates and the emulator main loop.
  getter frame_tstates : Int32 = 69888
  getter line_tstates : Int32 = 224
  getter display_start_tstate : Int32 = 14336
  getter machine_clock_hz : Int32 = 3_500_000

  # How long the maskable /INT line is held active by the ULA, in T-states. The CPU samples /INT at
  # instruction boundaries; if the demo HALTs (per-NOP boundary every 4T) or runs short
  # instructions, acceptance lands within a few T of the assertion. Default 32 for 48K/128K,
  # overridden to 36 in ULAPentagon.
  getter int_pulse_t : Int32 = 32

  # T-states *before* the frame boundary at which /INT is asserted.
  # Default 0 (assert at boundary). Pentagon overrides to 64 to model
  # the real Pentagon /INT mid-scanline timing (line 319, T_in 160 =
  # boundary - 64). Required to align race-the-beam Pentagon demos
  # that count T-states from /INT acceptance.
  getter int_assert_offset_t : Int32 = 0

  # Composite (border + paper) framebuffer dimensions in logical pixels.
  # Pentagon overrides this with a wider/taller window so multicolor border
  # demos (Across the Edge) show with the same proportions the demo was
  # authored for; 48K and 128K keep the historical 320×240
  # layout.
  #
  #   width                - composite framebuffer width
  #   height               - composite framebuffer height
  #   border_x             - left/right border in pixels
  #   border_top           - top border in scanlines (composite row 0 →
  #                          frame line (display_start_tstate //
  #                          line_tstates) - border_top)
  #   border_bottom        - bottom border in scanlines (height =
  #                          border_top + 192 + border_bottom)
  #   left_border_lead_t   - T-states of left border per scanline; the
  #                          painter shifts row_start BACK by this amount
  #                          so a transition at scanline T-offset 0 lands
  #                          at composite x = left_border_lead_t * 2 (the
  #                          paper edge).
  #   visible_window_t     - T-states of visible scanline (left border +
  #                          paper + right border, excluding HSYNC). The
  #                          painter only emits rectangles for transitions
  #                          inside this window; later transitions update
  #                          the running colour for the next row's left
  #                          border.
  def composite_dims : NamedTuple(width: Int32, height: Int32, border_x: Int32,
    border_top: Int32, border_bottom: Int32,
    left_border_lead_t: Int32, visible_window_t: Int32)
    {width: 320, height: 240, border_x: 32, border_top: 24, border_bottom: 24,
     left_border_lead_t: 16, visible_window_t: 160}
  end

  # Spectrum color palette - 16 entries (8 normal + 8 bright).
  # Each entry is {R, G, B}. Index = color (0-7) | bright_offset (0 or 8).
  PALETTE = {
    # Normal colors (bright = 0)
    {0x00_u8, 0x00_u8, 0x00_u8}, #  0: black
    {0x00_u8, 0x00_u8, 0xD7_u8}, #  1: blue
    {0xD7_u8, 0x00_u8, 0x00_u8}, #  2: red
    {0xD7_u8, 0x00_u8, 0xD7_u8}, #  3: magenta
    {0x00_u8, 0xD7_u8, 0x00_u8}, #  4: green
    {0x00_u8, 0xD7_u8, 0xD7_u8}, #  5: cyan
    {0xD7_u8, 0xD7_u8, 0x00_u8}, #  6: yellow
    {0xD7_u8, 0xD7_u8, 0xD7_u8}, #  7: white
    # Bright colors (bright = 1)
    {0x00_u8, 0x00_u8, 0x00_u8}, #  8: bright black (same as black)
    {0x00_u8, 0x00_u8, 0xFF_u8}, #  9: bright blue
    {0xFF_u8, 0x00_u8, 0x00_u8}, # 10: bright red
    {0xFF_u8, 0x00_u8, 0xFF_u8}, # 11: bright magenta
    {0x00_u8, 0xFF_u8, 0x00_u8}, # 12: bright green
    {0x00_u8, 0xFF_u8, 0xFF_u8}, # 13: bright cyan
    {0xFF_u8, 0xFF_u8, 0x00_u8}, # 14: bright yellow
    {0xFF_u8, 0xFF_u8, 0xFF_u8}, # 15: bright white
  }

  @memory : Z80::MemoryBus
  @keyboard : Array(UInt8)
  # Parallel matrix used by the joystick subsystem to inject keys
  # (Sinclair 1/2, Cursor). ANDed with @keyboard on port-0xFE reads so
  # physical and joystick presses compose without clobbering each other.
  @joy_keyboard : Array(UInt8)
  @framebuffer : Bytes

  # Kempston joystick port byte (active-high). Bits 0..4 = R/L/D/U/F.
  # Bits 5..7 always 0. Set by Spectrum::Input::Joystick; read on port 0x1F.
  property kempston_state : UInt8 = 0_u8

  # Whether the Kempston port responds at all. Disabled when no Kempston
  # driver is wired (so unrelated reads from A5-low ports fall through
  # to the floating bus, matching machines without a Kempston interface).
  property? kempston_enabled : Bool = false

  # Current border color (0-7).
  property border_color : UInt8 = 7_u8

  # Current flash state - when true, flash-attributed cells swap ink/paper.
  getter? flash_state : Bool = false

  # RGB framebuffer (256 x 192 x 3 bytes). Updated by `render_screen`.
  getter framebuffer

  # Current beeper output level (0 or 1). Updated on port 0xFE writes.
  getter beeper_level : UInt8 = 0_u8

  # Issue 2 vs Issue 3 model for port 0xFE bit-6 reads.
  #   Issue 3 (default; matches all 128K and post-1983 48K boards):
  #     bit 6 reflects the last bit-4 written to port 0xFE (EAR output).
  #   Issue 2 (1982-early-1983 48K boards):
  #     bit 6 reflects bits 3 OR 4 (MIC and EAR output).
  # Speedlock 4 and similar protections probe this distinction with
  # `OUT (FE),0; IN A,(FE)` self-tests; getting it wrong makes them
  # refuse to load.
  property issue : Int32 = 3

  # The bit-6 value the ULA returns on port 0xFE reads when no tape signal is active. Recomputed on
  # each port-0xFE write per the issue rule above. 0x40 = HIGH, 0x00 = LOW. Initialized to HIGH to
  # match the typical post-reset state where bit 4 hasn't yet been driven low.
  @last_bit6 : UInt8 = 0x40_u8

  # Frame counter for flash timing.
  @frame_counter : UInt32 = 0_u32

  # Last display line rendered to the framebuffer (-1 = none yet).
  # Used by the column-by-column renderer to track progress during
  # a frame. Reset to -1 on begin_frame. Updated by render_up_to_tstates.
  @last_rendered_line : Int32 = -1

  # Last rendered column on the current line (-1 = none yet, 0-31).
  # Together with @last_rendered_line, tracks the beam position at
  # character-column granularity for mid-scanline rendering accuracy.
  @last_rendered_col : Int32 = -1

  # CPU reference for reading T-states during beeper transitions.
  # Set via `cpu=` after both ULA and CPU are created.
  @cpu : Z80::CPU? = nil

  # Audio mixer - handles beeper/tape mixing, sample generation, and
  # DC-blocking filter. Owns the beeper transition list and tape audio cursor.
  getter mixer : Spectrum::Audio::AudioMixer = Spectrum::Audio::AudioMixer.new

  # Border color transitions recorded during the current frame.
  # Used to render per-scanline border stripes (e.g. loading stripes).
  getter border_transitions : Array({Int64, UInt8}) = Array({Int64, UInt8}).new

  # T-state at which the current frame started (set by `begin_frame`).
  getter frame_start_tstates : Int64 = 0

  # Border color at the start of the current frame.
  getter frame_border_start : UInt8 = 7_u8

  # Beam-following painter (default). The ULA maintains a composite
  # (border+paper) framebuffer painted in lockstep with the CPU.
  #
  # For BORDER pairs the painter writes one pixel-pair per T-state.
  # For PAPER pairs the painter latches the bitmap+attribute byte ONCE
  # per character cell at a machine-specific sub-cell offset
  # (`@cell_latch_offset`, default pair 2 on Sinclair / pair 0 on
  # Pentagon - see below). All 4 pairs of the cell are then emitted
  # from that single read. This avoids mid-cell "tearing" when a demo
  # writes the byte/attr at a precise T inside the cell's display
  # window (e.g. Ultraviolet's per-scanline attribute rewrite would
  # otherwise leave a 2-pixel jog on the cell where the write commits
  # between pair 0 and pair 1).
  #
  # Border latches and screen-memory writes flush the painter to the
  # current beam position before mutating state, so the beam paints
  # with the value that was live at that T.
  # The legacy renderer (border_transitions + render_scanline_columns)
  # is retained behind LEGACY_PAINTER=1 for parity comparison and as a
  # fallback if the beam painter regresses any specific scene.
  # `beam_painter` constructor arg, when non-nil, overrides the env-derived
  # default - used by specs to lock a known painter regardless of env.
  #
  # PER_PAIR_PAPER_PAINT=1 opts back into the older per-pair paper read
  # (one memory fetch per pair) - kept as an escape hatch in case the
  # cell-end latch regresses a specific scene.
  @beam_painter_enabled : Bool
  @per_pair_paper_paint : Bool
  @cell_latch_offset : Int32
  @composite_fb : Bytes? = nil
  # Composite history, most-recent first: @prev1 = frame N-1, @prev2 =
  # N-2. Snapshotted in begin_frame before the painter overwrites
  # @composite_fb. The GUI's gigascreen modes combine these (sliding =
  # N + N-1; pair = disjoint pairs of N/N-1/N-2; interlace = N and N-1 on
  # alternate rows) so demos like Ultraviolet that alternate attribute
  # sets per frame look like a CRT would render them, instead of strobing
  # on instant-response LCDs.
  @prev1_composite_fb : Bytes? = nil
  @prev2_composite_fb : Bytes? = nil
  @beam_t : Int64 = 0_i64   # frame-relative T cursor (0..frame_tstates-1)
  @anchor_t : Int64 = 0_i64 # frame-relative T mapped to composite (0,0)

  # Returns true if the beam-following painter is active for this ULA.
  def beam_painter? : Bool
    @beam_painter_enabled
  end

  # The composite framebuffer when beam painter is active; nil otherwise.
  # Sized (composite_w × composite_h × 3) per machine. Allocated lazily
  # on first frame so subclass overrides of `composite_dims` apply.
  def composite_framebuffer : Bytes?
    return unless @beam_painter_enabled
    @composite_fb || ensure_composite_fb
  end

  # Previous frame's composite framebuffer (N-1). Nil until the second
  # frame completes; same dimensions as `composite_framebuffer`.
  def previous_composite_framebuffer : Bytes?
    return unless @beam_painter_enabled
    @prev1_composite_fb
  end

  # Composite from two frames ago (N-2). Nil until enough frames have
  # been rendered; same dimensions as `composite_framebuffer`.
  def composite_history_2 : Bytes?
    return unless @beam_painter_enabled
    @prev2_composite_fb
  end

  # Parity (0/1) of the frame counter, used by the gigascreen Pair and
  # Interlace modes to keep the phase assignment temporally stable.
  def frame_parity : Int32
    (@frame_counter & 1).to_i32
  end

  private def ensure_composite_fb : Bytes
    fb = @composite_fb
    return fb if fb
    dims = composite_dims
    fb = Bytes.new(dims[:width] * dims[:height] * 3, 0_u8)
    @composite_fb = fb
    fb
  end

  # Tape player for loading TZX/TAP files. When set and playing, the tape's
  # EAR signal is fed into bit 6 of port 0xFE reads.
  @tape : Spectrum::Tape::Cassette? = nil

  # Gets the tape player.
  def tape : Spectrum::Tape::Cassette?
    @tape
  end

  # Sets the tape player and resets the mixer's audio cursor.
  def tape=(tape : Spectrum::Tape::Cassette?) : Nil
    @tape = tape
    @mixer.tape = tape
  end

  # Creates a ULA wired to the given Spectrum memory.
  # The ULA reads the display file and attributes directly from this memory.
  def initialize(@memory : Z80::MemoryBus, beam_painter : Bool? = nil)
    @keyboard = Array.new(KEYBOARD_ROWS, 0xFF_u8)     # all keys released (active low)
    @joy_keyboard = Array.new(KEYBOARD_ROWS, 0xFF_u8) # joystick-injected matrix, also active low
    @framebuffer = Bytes.new(SCREEN_WIDTH * SCREEN_HEIGHT * 3, 0_u8)
    @beam_painter_enabled = beam_painter.nil? ? (ENV["LEGACY_PAINTER"]? != "1") : beam_painter
    @per_pair_paper_paint = ENV["PER_PAIR_PAPER_PAINT"]? == "1"
    # Cell-latch offset (0..3) within a character cell's 4-T display window.
    # 0 = latch at cell-start (pair 0). 3 = latch at cell-end (pair 3).
    #
    # Default is machine-specific via `default_cell_latch_offset`:
    #   - 48K/128K/+2/+2A/+3 default to 2 (pair 2 = pixel 4 of cell).
    #   - Pentagon overrides to 0 (pair 0 = pixel 0).
    #
    # Sinclair ULA: the canonical reference is Chris Smith's "The ZX
    # Spectrum ULA: How to Design a Microcomputer" (2010), Chapters
    # 12-14. Smith describes a double-buffered fetch path - bytes go
    # RAM -> data latch -> output latch. The output latch is reloaded
    # synchronously with the pixel clock once every 8 pixels (= every
    # 4 T-states), so the byte displayed for cell N is whatever was
    # held by the data latch at the output-load instant. The data
    # latches themselves are written by DataLatch / AttrLatch pulses
    # whose timing "spans the end of one output period and the
    # beginning of the next" (Ch.14, Sequence Overview). A single
    # per-cell read in our painter approximates this latched-once-per
    # -cell behaviour; the exact sub-cell T offset is chosen
    # empirically (see below).
    #
    # Pentagon's clone ULA is not covered by Smith's book, so its
    # behaviour here is taken purely from observing the reference
    # demo recording.
    #
    # The chosen defaults eliminate the visible jogs in:
    #   - Ultraviolet F8557 city scroll on 128K (cell 10 attribute rewrite)
    #   - Across-the-Edge F8500 balls scene on Pentagon (cell 31)
    # without regressing any other tested scene (Across-the-Edge
    # presents/checker/wave/hiphop, Ultraviolet F6000, 48K/128K/Pentagon
    # boot screens are all pixel-identical to the legacy per-pair painter).
    #
    # CELL_LATCH_OFFSET env var overrides the default for experiments.
    @cell_latch_offset = (ENV["CELL_LATCH_OFFSET"]?.try(&.to_i?) || default_cell_latch_offset).clamp(0, 3)
  end

  # Default cell-latch offset for this ULA model. Sinclair ULA defaults
  # to 2 (pair 2 = pixel 4, the middle of the cell's 4-T display
  # window). Pentagon overrides to 0. See @cell_latch_offset for the
  # full rationale.
  protected def default_cell_latch_offset : Int32
    2
  end

  # Connects the CPU for beeper timing. Must be called after both the ULA and CPU are created, since
  # they have a circular dependency (CPU → ULA via IOBus, ULA → CPU for T-state reads).
  def cpu=(@cpu : Z80::CPU)
  end

  # Reads from a ULA port (any even port, selected by bit 0 = 0).
  #
  # Returns the keyboard state for the selected half-row(s). The high byte of
  # the port address selects rows: a cleared bit selects that row. When multiple
  # rows are selected, their states are ANDed together.
  #
  # Bit layout of the returned byte:
  #   Bits 0-4: key states (0 = pressed, active low)
  #   Bit 5:    unused (1)
  #   Bit 6:    EAR input / tape (1 = no signal)
  #   Bit 7:    unused (1)
  #
  # Non-ULA ports (odd address) return the floating bus value - the byte
  # the ULA is currently fetching from screen memory, or 0xFF outside the
  # contended window. Renegade and similar 128K games use `IN A,(#FF)`
  # loops to detect beam position; without floating bus they wait an extra
  # frame for fallback sync, halving in-game speed.
  def read(port : UInt16) : UInt8
    @on_io_read.try &.call(port)
    peek(port)
  end

  # The value `read` returns for `port`, without firing the debugger hook.
  def peek(port : UInt16) : UInt8
    if port & 0x01 != 0
      # Kempston joystick interface: A0=1 and A5=0 (loose decoding, so 0x1F, 0x3F, 0x5F, 0x7F all
      # respond). Bits 0..4 are R/L/D/U/F active-high; 5..7 always 0. Only respond when an emulated
      # Kempston is plugged in - otherwise non-Kempston software probing these ports should see the
      # floating bus.
      if @kempston_enabled && (port & 0x0020) == 0
        return @kempston_state & 0x1F_u8
      end
      cpu = @cpu
      return cpu ? floating_bus_value(cpu.tstates) : 0xFF_u8
    end

    result = 0xFF_u8
    high = (port >> 8).to_u8
    KEYBOARD_ROWS.times do |row|
      if high & (1 << row) == 0 # this half-row is selected
        # AND physical + joystick-injected matrices so both sources of
        # held keys compose. Only bits 0..4 come from the matrices.
        result &= (@keyboard[row] & @joy_keyboard[row]) | 0xE0_u8
      end
    end

    # Determine bit 6 (EAR input). When the tape is playing, the tape
    # supplies the level; otherwise bit 6 reflects the last bit-4 (Issue
    # 3) or bit-3-or-4 (Issue 2) value written to port 0xFE. Loaders
    # like Speedlock 4 use this distinction as a self-test.
    bit6 = @last_bit6
    if tape = @tape
      if tape.playing?
        if cpu = @cpu
          bit6 = tape.ear_bit(cpu.tstates)
        end
      end
    end
    result = (result & 0xBF_u8) | bit6

    result
  end

  # Writes to a ULA port (any even port, selected by bit 0 = 0).
  #
  # Bit layout of the written byte:
  #   Bits 0-2: border color
  #   Bit 3:    MIC output (ignored - no tape support yet)
  #   Bit 4:    EAR / beeper output
  def write(port : UInt16, value : UInt8) : Nil
    @on_io_write.try &.call(port, value)
    return if port & 0x01 != 0
    new_border = value & 0x07
    if new_border != @border_color
      if cpu = @cpu
        # Recording offset: see spec/spectrum/border_recording_offset_spec.cr.
        # The latched T is OUT_start + 7, matching empirical F2200 alignment.
        latch_t = cpu.tstates - 2
        @border_transitions << {latch_t, new_border}
        if @beam_painter_enabled
          # Flush composite with the OLD border color up to the latch T,
          # then the next paint operation picks up the new color.
          flush_paint_to(latch_t - @frame_start_tstates)
        end
      end
      @border_color = new_border
    end
    new_beeper = (value >> 4) & 0x01
    if new_beeper != @beeper_level
      if cpu = @cpu
        @mixer.record_beeper(cpu.tstates, new_beeper)
      end
      @beeper_level = new_beeper
    end

    # Update the persistent EAR-input bit per Issue 2/3 rules. Issue 3 follows bit 4 (EAR output)
    # only; Issue 2 follows bits 3 OR 4 (MIC and EAR output).
    mask = @issue == 2 ? 0x18_u8 : 0x10_u8
    @last_bit6 = (value & mask) != 0 ? 0x40_u8 : 0x00_u8
  end

  # Presses a key by clearing its bit in the keyboard matrix.
  # *row*: half-row index (0-7), *bit*: key position within the row (0-4).
  def key_down(row : Int32, bit : Int32) : Nil
    @keyboard[row] &= ~(1 << bit).to_u8
  end

  # Releases a key by setting its bit in the keyboard matrix.
  # *row*: half-row index (0-7), *bit*: key position within the row (0-4).
  def key_up(row : Int32, bit : Int32) : Nil
    @keyboard[row] |= (1 << bit).to_u8
  end

  # Joystick-injected key press (Sinclair / Cursor interfaces). Stored in a separate matrix so
  # simultaneous physical key presses on the same bit are not released when the joystick lets go.
  def joy_key_down(row : Int32, bit : Int32) : Nil
    @joy_keyboard[row] &= ~(1 << bit).to_u8
  end

  def joy_key_up(row : Int32, bit : Int32) : Nil
    @joy_keyboard[row] |= (1 << bit).to_u8
  end

  # Mutable display/input state the rewind ring must restore but SZX does
  # not carry (flash phase, frame counter, beeper level, EAR latch, and the
  # keyboard matrices). Border + paging + AY registers come from SZX; RAM
  # from the delta. AY oscillator phase is intentionally omitted - audio is
  # muted during rewind, so a brief resync on resume is acceptable.
  record RewindState,
    border_color : UInt8,
    flash_state : Bool,
    frame_counter : UInt32,
    beeper_level : UInt8,
    last_bit6 : UInt8,
    keyboard : Array(UInt8),
    joy_keyboard : Array(UInt8)

  def capture_rewind_state : RewindState
    RewindState.new(@border_color, @flash_state, @frame_counter,
      @beeper_level, @last_bit6, @keyboard.dup, @joy_keyboard.dup)
  end

  def restore_rewind_state(s : RewindState) : Nil
    @border_color = s.border_color
    @flash_state = s.flash_state
    @frame_counter = s.frame_counter
    @beeper_level = s.beeper_level
    @last_bit6 = s.last_bit6
    s.keyboard.each_with_index { |v, i| @keyboard[i] = v }
    s.joy_keyboard.each_with_index { |v, i| @joy_keyboard[i] = v }
  end

  # Prepares the ULA for a new frame. Records the starting T-state,
  # resets border transitions, and forwards to the audio mixer.
  def begin_frame(tstates : Int64) : Nil
    @frame_start_tstates = tstates
    @frame_border_start = @border_color
    @border_transitions.clear
    @last_rendered_line = -1
    @last_rendered_col = -1
    @mixer.begin_frame(tstates, @beeper_level)

    if @beam_painter_enabled
      ensure_composite_fb
      # @composite_fb still holds the just-finished frame; stash it as
      # the previous composite before the painter overwrites it.
      snapshot_previous_composite
      @beam_t = 0_i64
      dims = composite_dims
      line_t = @line_tstates.to_i64
      # anchor_t = frame-relative T at which the beam is at composite (0,0).
      # Derived from display_start_tstate (= T at which paper line 0 starts):
      # composite (paper_x_start, paper_y_start) = (border_x, border_top) is
      # painted at frame_T = anchor_t + border_top*line_t + lead_t, which
      # must equal display_start_tstate. Solve for anchor_t.
      #
      # For 48K and Pentagon, display_start is an exact multiple of line_t
      # so the previous truncating formula gave the same answer. For 128K
      # (display_start = 14362, line_t = 228), truncating dropped 226T of
      # offset, mis-aligning every paper-attribute live-read by that much.
      @anchor_t = @display_start_tstate.to_i64 -
                  dims[:border_top].to_i64 * line_t -
                  dims[:left_border_lead_t].to_i64
    end
  end

  # Syncs the mixer's tape audio cursor to the tape's current position.
  # Call after seeking the tape to a new segment.
  def sync_tape_audio(tstates : Int64) : Nil
    @mixer.sync_tape_audio(tstates)
  end

  # Signals the end of a frame. Advances the flash counter and toggles
  # the flash state every `FLASH_TOGGLE_FRAMES` frames.
  def end_frame : Nil
    @frame_counter &+= 1
    if @frame_counter % FLASH_TOGGLE_FRAMES == 0
      @flash_state = !@flash_state
    end
  end

  # Shift the composite history down (N-1 -> N-2) and copy the
  # just-finished frame into the N-1 slot, before the painter starts
  # overwriting @composite_fb for the new frame. Called from `begin_frame`
  # while @composite_fb still holds the previous frame's content. The
  # oldest buffer is recycled as the new N-1 target, so steady state does
  # exactly one copy per frame and never allocates. The history is what
  # the GUI's gigascreen modes (and the headless `dump-screen blend` flag)
  # combine.
  private def snapshot_previous_composite : Nil
    cur = @composite_fb
    return if cur.nil?
    recycled = @prev2_composite_fb
    @prev2_composite_fb = @prev1_composite_fb
    if recycled.nil? || recycled.size != cur.size
      recycled = Bytes.new(cur.size)
    end
    cur.copy_to(recycled)
    @prev1_composite_fb = recycled
  end

  # Fills *buffer* with Float32 audio samples for the current frame. Delegates to the AudioMixer
  # using this ULA's machine clock and frame length, so 48K and 128K each produce the right sample
  # count for their real frame duration. Returns the number of samples written.
  #
  # *speed_scale* is the audio-speed-mode multiplier (1.0 = real time). Only
  # AudioSpeedMode::RateCompress passes a value != 1.0; the other modes leave it at 1.0 and
  # reconcile target speed downstream (resampling or time-stretching the output). One scalar
  # rather than per-source clock overrides means callers can't accidentally desync the beeper
  # clock from the AY clock.
  def generate_audio(buffer : Slice(Float32), sample_rate : Int32,
                     frame_tstates : Int64 = @frame_tstates.to_i64,
                     speed_scale : Float64 = 1.0) : Int32
    @mixer.generate(buffer, sample_rate, frame_tstates, @machine_clock_hz, speed_scale)
  end

  # Resets audio state for clean transitions (e.g. leaving MAX speed mode).
  # Delegates to the AudioMixer.
  def reset_audio_state : Nil
    @mixer.reset_audio_state
  end

  # Sets the master volume on the audio mixer (0.0-1.0).
  def master_volume=(vol : Float32) : Nil
    @mixer.master_volume = vol
  end

  # Returns the byte the ULA is currently fetching from screen memory at
  # the given T-state - the "floating bus" value seen by CPU reads from
  # unattached even ports. Outside the active display fetch window
  # (top/bottom border, horizontal blanking past the 32 character columns,
  # all of vertical retrace) the bus is idle and reads as 0xFF.
  #
  # Within each scanline the ULA fetches in 8-T-state blocks, two columns
  # per block, in the canonical pattern P P A A P P A A:
  #   offset 0,1 → pixel(col)    offset 4,5 → pixel(col+1)
  #   offset 2,3 → attr(col)     offset 6,7 → attr(col+1)
  def floating_bus_value(tstates : Int64) : UInt8
    frame_offset = (tstates % @frame_tstates).to_i32
    display_offset = frame_offset - @display_start_tstate
    return 0xFF_u8 if display_offset < 0

    line = display_offset // @line_tstates
    return 0xFF_u8 if line >= 192

    line_t = display_offset % @line_tstates
    return 0xFF_u8 if line_t >= 128

    col = (line_t >> 3) << 1
    block_offset = line_t & 7

    case block_offset
    when 0, 1 then read_pixel_byte(line, col)
    when 2, 3 then read_attr_byte(line, col)
    when 4, 5 then read_pixel_byte(line, col + 1)
    else           read_attr_byte(line, col + 1)
    end
  end

  # Reads one pixel byte from the active screen for floating-bus reporting.
  # 48K reads through the address space (always page 5 at 0x4000); ULA128K
  # overrides to read from page 7 when the shadow screen is selected.
  protected def read_pixel_byte(line : Int32, col : Int32) : UInt8
    addr = (DISPLAY_START.to_i32 | ((line & 0xC0) << 5) |
            ((line & 0x07) << 8) | ((line & 0x38) << 2)) + col
    @memory.read(addr.to_u16)
  end

  # Reads one attribute byte from the active screen for floating-bus reporting.
  protected def read_attr_byte(line : Int32, col : Int32) : UInt8
    addr = ATTR_START.to_i32 + (line >> 3) * 32 + col
    @memory.read(addr.to_u16)
  end

  # Renders display columns up to the beam position corresponding to the
  # given T-state. Called from the main loop after each cpu.step.
  #
  # A scanline's 32 columns are rendered ONCE, at the line-transition
  # moment when the beam crosses into the next line. Reading attr/pixel
  # bytes - and (on 128K/Pentagon) the active screen page - at end-of-
  # scanline matches Pentagon clones that flip 0x7FFD bit 3 mid-line via
  # port 0x7EFD (which lax 128K decoding maps to 0x7FFD). The "Across
  # the Edge" demo by Demarche relies on the per-scanline page flip
  # latching at line boundaries; race-the-beam rendering split each
  # scanline across two pages and clipped the leftmost "pr" of the
  # rainbow "presents" word.
  #
  # NIRVANA+ and similar mid-scanline attribute engines continue to
  # work: their writes accumulate in attribute memory through the
  # scanline, and the end-of-line read captures whatever the demo left
  # for that scanline. Each cell's attr/pixel byte at end-of-line is
  # the value the ULA would have fetched at that cell on real hardware
  # (assuming the demo writes each cell's attr once per scanline, which
  # is the standard NIRVANA+ pattern).
  def render_up_to_tstates(tstates : Int64) : Nil
    if @beam_painter_enabled
      # In beam mode the painter is driven by tick(dt) from the run loop. Catchup callers (memory
      # write hooks pre-committing screen RAM) flush to the requested T so the beam has painted with
      # the OLD value at every pixel-pair before the commit. Border-latch flushes go through the
      # same primitive from `write`.
      flush_paint_to(tstates - @frame_start_tstates)
      return
    end

    # Beam position within the frame, aligned to ULA timing.
    # Uses machine-specific timing (48K: 69888/224, 128K: 70908/228).
    frame_offset = (tstates % @frame_tstates).to_i32
    display_offset = frame_offset - @display_start_tstate
    return if display_offset < 0 # still in top border

    current_line = display_offset // @line_tstates

    if current_line > 191
      # Past all display lines - finish any remaining columns/lines.
      finish_pending_scanlines(191)
      return
    end

    # The catchup path (memory write hook) invokes us with `cpu.tstates + 2`, so the next call from
    # the main loop arrives with a slightly *smaller* tstates than we already processed. When the
    # catchup crosses a scanline boundary, the subsequent main-loop call lands in the previous line
    # and would otherwise satisfy `lrl > current_line`, which used to reset tracking and re-render
    # lines from current memory - overwriting earlier per-T-state renders with stale state. The
    # frame-wrap reset is handled by `begin_frame`, so any non-strictly-forward call here is a
    # no-op.
    return if current_line < @last_rendered_line

    if current_line > @last_rendered_line
      # Render the previous line fully (deferred from when the beam was
      # inside it) plus any intermediate complete lines we skipped over.
      # Each line N is rendered at the transition from N to N+1.
      start_line = @last_rendered_line.clamp(0, 191)
      end_line = (current_line - 1).clamp(-1, 191)
      if end_line >= start_line
        (start_line..end_line).each do |y|
          render_scanline_columns(y, 0, 31)
        end
      end

      # Start tracking the new line. The new line itself is NOT rendered
      # yet - defer until the beam crosses into the line *after* it.
      @last_rendered_line = current_line
      @last_rendered_col = -1
    end
  end

  # Finishes rendering all display columns up to and including the given line.
  # Called when the beam moves past the display area or at frame boundaries.
  private def finish_pending_scanlines(up_to_line : Int32) : Nil
    # Complete the partial line.
    if @last_rendered_line >= 0 && @last_rendered_col < 31
      render_scanline_columns(@last_rendered_line, @last_rendered_col + 1, 31)
    end
    # Render all unrendered complete lines.
    start = (@last_rendered_line + 1).clamp(0, 191)
    (start..up_to_line).each do |y|
      render_scanline_columns(y, 0, 31)
    end
    @last_rendered_line = up_to_line
    @last_rendered_col = 31
  end

  # Renders a range of character columns on display scanline *y* (0-191).
  # Reads each column's pixel and attribute bytes from memory at the moment
  # of rendering, capturing mid-scanline changes by NIRVANA+ and similar
  # engines that rewrite attributes between ULA fetch points.
  #
  # *from_col* and *to_col* are character column indices (0-31 inclusive).
  def render_scanline_columns(y : Int32, from_col : Int32, to_col : Int32) : Nil
    # Compute the display file address for this scan line.
    line_addr = (DISPLAY_START.to_i32 | ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)).to_u16

    # Attribute base address for this character row (y / 8).
    attr_base = (ATTR_START.to_i32 + (y >> 3) * 32).to_u16

    (from_col..to_col).each do |col|
      pixels = @memory.read(line_addr &+ col.to_u16)
      attr = @memory.read(attr_base &+ col.to_u16)

      # Decode attribute: F B PPP III.
      flash = (attr & 0x80) != 0
      bright = (attr & 0x40) >> 3 # 0 or 8, used as palette offset
      paper = ((attr >> 3) & 0x07) | bright
      ink = (attr & 0x07) | bright

      # Flash swaps ink and paper when flash_state is active.
      if flash && @flash_state
        ink, paper = paper, ink
      end

      ink_rgb = PALETTE[ink]
      paper_rgb = PALETTE[paper]

      # Expand 8 pixels, MSB = leftmost.
      fb_offset = (y * SCREEN_WIDTH + col * 8) * 3
      8.times do |bit|
        rgb = (pixels & (0x80_u8 >> bit)) != 0 ? ink_rgb : paper_rgb
        @framebuffer[fb_offset] = rgb[0]
        @framebuffer[fb_offset + 1] = rgb[1]
        @framebuffer[fb_offset + 2] = rgb[2]
        fb_offset += 3
      end
    end
  end

  # Renders a complete display scanline *y* (0-191) into the framebuffer.
  # Convenience wrapper that renders all 32 character columns.
  def render_scanline(y : Int32) : Nil
    render_scanline_columns(y, 0, 31)
  end

  # Renders the complete display into the framebuffer.
  #
  # In the normal emulation loop, render_up_to_tstates has already rendered
  # most or all columns during CPU execution. This method renders only the
  # remaining columns (fast when all are done). For standalone use
  # (e.g., after snapshot loading or in tests), it renders all 192 lines.
  def render_screen : Nil
    if @beam_painter_enabled
      # Flush to end of frame so the composite buffer is complete.
      flush_paint_to(@frame_tstates.to_i64)
      return
    end

    # Complete any partially-rendered line.
    if @last_rendered_line >= 0 && @last_rendered_col < 31
      render_scanline_columns(@last_rendered_line, @last_rendered_col + 1, 31)
    end
    # Render remaining unrendered lines.
    start = @last_rendered_line >= 0 ? @last_rendered_line + 1 : 0
    (start...192).each { |y| render_scanline_columns(y, 0, 31) }
    @last_rendered_line = -1
    @last_rendered_col = -1
  end

  # Paint pixel-pairs into the composite framebuffer from @beam_t up to
  # (but not including) target_frame_t. target_frame_t is frame-relative
  # (0..frame_tstates). Clamps to [@beam_t, frame_tstates].
  #
  # Called from:
  #   * `tick(dt)` - main run-loop advance
  #   * `write()` - flush with OLD border color before latching the new
  #   * `render_up_to_tstates` - memory-write catchup, paint with OLD
  #                              screen byte before the new one commits
  protected def flush_paint_to(target_frame_t : Int64) : Nil
    return unless @beam_painter_enabled
    target = target_frame_t.clamp(@beam_t, @frame_tstates.to_i64)
    return if target <= @beam_t

    fb = ensure_composite_fb
    dims = composite_dims
    geo = BeamGeometry.new(@anchor_t, @line_tstates.to_i64, dims)
    border_rgb = PALETTE[@border_color]

    t = @beam_t
    while t < target
      pos = geo.position_at(t)
      if pos.nil?
        t += 1
        next
      end

      if !geo.paper?(pos[:x], pos[:y])
        paint_border_pair(fb, pos[:x], pos[:y], geo.width,
          border_rgb[0], border_rgb[1], border_rgb[2])
        t += 1
        next
      end

      if @per_pair_paper_paint
        paint_paper_pair(fb, pos[:x], pos[:y], geo.width,
          geo.paper_x_start, geo.paper_y_start)
        t += 1
        next
      end

      # Cell-end latched mode: defer paper painting until the cell's 4-T
      # display window is fully behind us (i.e. target > cell_end_t). At
      # that point all CPU writes that real ULA would have captured for
      # this cell have been committed via the memory-write catchup, and
      # reading bitmap+attr now gives the correct latched value.
      screen_x = pos[:x] - geo.paper_x_start
      cell_n = screen_x // 8
      pair_in_cell = (screen_x & 7) // 2
      cell_start_t = t - pair_in_cell.to_i64
      latch_t = cell_start_t + @cell_latch_offset.to_i64
      cell_end_t = cell_start_t + 3
      if latch_t >= target
        # Latch point not yet reached - leave @beam_t and resume next flush.
        break
      end

      paint_paper_cell(fb, cell_n, pos[:y], pair_in_cell, geo.width,
        geo.paper_x_start, geo.paper_y_start)
      t = cell_end_t + 1
    end
    @beam_t = t
  end

  # Geometry helper: maps frame-relative T-states to composite (x, y) and decides paper vs border
  # classification. Extracted from flush_paint_to so the hot loop stays readable.
  private struct BeamGeometry
    @anchor : Int64
    @line_t : Int64
    @height : Int32
    @visible_line_t : Int64
    @paper_x_end : Int32
    @paper_y_end : Int32
    getter width : Int32
    getter paper_x_start : Int32
    getter paper_y_start : Int32

    def initialize(@anchor : Int64, @line_t : Int64,
                   dims : NamedTuple(width: Int32, height: Int32,
                     border_x: Int32, border_top: Int32, border_bottom: Int32,
                     left_border_lead_t: Int32, visible_window_t: Int32))
      @width = dims[:width]
      @height = dims[:height]
      @visible_line_t = dims[:visible_window_t].to_i64
      @paper_x_start = dims[:border_x]
      @paper_x_end = dims[:border_x] + SCREEN_WIDTH
      @paper_y_start = dims[:border_top]
      @paper_y_end = dims[:border_top] + SCREEN_HEIGHT
    end

    # Returns {x, y} of the pixel-pair painted at frame-relative T `t`, or nil if t falls in a
    # non-visible region (vertical or horizontal retrace, off-screen).
    def position_at(t : Int64) : NamedTuple(x: Int32, y: Int32)?
      rel = t - @anchor
      return if rel < 0
      y = (rel // @line_t).to_i32
      return if y >= @height
      line_off = (rel - y.to_i64 * @line_t).to_i32
      return if line_off >= @visible_line_t.to_i32
      x = line_off * 2
      return if x < 0 || x >= @width
      {x: x, y: y}
    end

    def paper?(x : Int32, y : Int32) : Bool
      y >= @paper_y_start && y < @paper_y_end &&
        x >= @paper_x_start && x < (@paper_x_end - 1)
    end
  end

  # Paint a single 2-pixel border slice at composite (x, y).
  protected def paint_border_pair(fb : Bytes, x : Int32, y : Int32, width : Int32,
                                  r : UInt8, g : UInt8, b : UInt8) : Nil
    o = (y * width + x) * 3
    fb[o] = r; fb[o + 1] = g; fb[o + 2] = b
    fb[o + 3] = r; fb[o + 4] = g; fb[o + 5] = b
  end

  # Paint all remaining pairs of character cell `cell_n` at composite y, starting from
  # `start_pair` (0..3). Reads bitmap + attribute byte once, then expands into 2 * (4 - start_pair)
  # pixels. Used by the default (cell-end-latched) painter path so the whole cell is rendered from
  # one consistent memory read - matching real ULA latch semantics.
  protected def paint_paper_cell(fb : Bytes, cell_n : Int32, y : Int32, start_pair : Int32,
                                 width : Int32, paper_x_start : Int32, paper_y_start : Int32) : Nil
    screen_y = y - paper_y_start

    pixels = read_pixel_byte(screen_y, cell_n)
    attr = read_attr_byte(screen_y, cell_n)

    flash = (attr & 0x80) != 0
    bright = (attr & 0x40) >> 3
    paper = ((attr >> 3) & 0x07) | bright
    ink = (attr & 0x07) | bright
    if flash && @flash_state
      ink, paper = paper, ink
    end
    ink_rgb = PALETTE[ink]
    paper_rgb = PALETTE[paper]

    cell_x_base = paper_x_start + cell_n * 8
    (start_pair..3).each do |pair|
      x = cell_x_base + pair * 2
      bit = pair * 2
      mask0 = (0x80_u8 >> bit)
      mask1 = (0x80_u8 >> (bit + 1))
      rgb0 = (pixels & mask0) != 0 ? ink_rgb : paper_rgb
      rgb1 = (pixels & mask1) != 0 ? ink_rgb : paper_rgb
      o = (y * width + x) * 3
      fb[o] = rgb0[0]; fb[o + 1] = rgb0[1]; fb[o + 2] = rgb0[2]
      fb[o + 3] = rgb1[0]; fb[o + 4] = rgb1[1]; fb[o + 5] = rgb1[2]
    end
  end

  # Paint a 2-pixel paper slice at composite (x, y). Reads pixel/attr bytes from screen memory NOW
  # (live). Only used when PER_PAIR_PAPER_PAINT=1 selects the legacy per-pair path.
  private def paint_paper_pair(fb : Bytes, x : Int32, y : Int32, width : Int32,
                               paper_x_start : Int32, paper_y_start : Int32) : Nil
    screen_y = y - paper_y_start # 0..191
    screen_x = x - paper_x_start # 0..255 (always even at pair boundary)
    col = screen_x >> 3          # 0..31
    bit_in_byte = screen_x & 7   # 0..6 (even)

    pixels = read_pixel_byte(screen_y, col)
    attr = read_attr_byte(screen_y, col)

    flash = (attr & 0x80) != 0
    bright = (attr & 0x40) >> 3
    paper = ((attr >> 3) & 0x07) | bright
    ink = (attr & 0x07) | bright
    if flash && @flash_state
      ink, paper = paper, ink
    end
    ink_rgb = PALETTE[ink]
    paper_rgb = PALETTE[paper]

    # Two pixels: MSB-first bit indexing.
    mask0 = (0x80_u8 >> bit_in_byte)
    mask1 = (0x80_u8 >> (bit_in_byte + 1))
    rgb0 = (pixels & mask0) != 0 ? ink_rgb : paper_rgb
    rgb1 = (pixels & mask1) != 0 ? ink_rgb : paper_rgb

    o = (y * width + x) * 3
    fb[o] = rgb0[0]; fb[o + 1] = rgb0[1]; fb[o + 2] = rgb0[2]
    fb[o + 3] = rgb1[0]; fb[o + 4] = rgb1[1]; fb[o + 5] = rgb1[2]
  end
end
