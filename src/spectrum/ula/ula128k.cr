# ZX Spectrum 128K ULA - extends the 48K ULA with bank-switching I/O,
# shadow screen support, and AY-3-8912 sound chip.
#
# The 128K ULA intercepts three groups of I/O ports:
#   - Port 0x7FFD: paging control (forwarded to Memory128K)
#   - Port 0xFFFD: AY register select (write) / register read
#   - Port 0xBFFD: AY register data write
#
# It also overrides screen rendering to support the shadow screen
# (RAM page 7) when selected via bit 3 of port 0x7FFD.
#
# All other ULA behavior (port 0xFE keyboard/border/beeper, display format,
# frame timing, flash, audio) is inherited from the 48K ULA unchanged.
class Spectrum::ULA::ULA128K < Spectrum::ULA::ULA48K
  # Typed reference to the 128K memory for paging and direct page access.
  @memory128k : Spectrum::Memory::Memory128K

  # AY-3-8912 sound chip. Owned by this ULA, wired to the audio mixer.
  getter ay : Spectrum::Audio::AY = Spectrum::Audio::AY.new

  # Creates a 128K ULA connected to the given 128K memory. Wires the AY chip to the audio mixer for
  # output mixing. Sets 128K-specific frame timing (228 T-states/line, 70908/frame).
  def initialize(@memory128k : Spectrum::Memory::Memory128K, beam_painter : Bool? = nil)
    super(@memory128k.as(Z80::MemoryBus), beam_painter)
    @mixer.ay = @ay
    # 128K ULA timing differs from 48K: 228 T-states/line (not 224), 311 lines/frame (not 312),
    # 70908 T-states/frame (not 69888). The display starts at T-state 14362 (not 14336). These
    # values are critical for cycle-exact engines that time attribute writes to the ULA's scanline
    # fetch pattern.
    @frame_tstates = 70908
    @line_tstates = 228
    @display_start_tstate = 14362
    @machine_clock_hz = 3_546_900
  end

  # Writes to an I/O port. Intercepts AY and paging ports, then delegates
  # to the parent ULA for port 0xFE handling.
  #
  # Port decoding (active bits / mask):
  #   0xFFFD - AY register select: A15=1, A14=1, A1=0 → (port & 0xC002) == 0xC000
  #   0xBFFD - AY data write:      A15=1, A14=0, A1=0 → (port & 0xC002) == 0x8000
  #   0x7FFD - Paging control:     A15=0, A1=0         → (port & 0x8002) == 0x0000
  #
  # The parent's even-port guard prevents odd ports (0x7FFD, 0xFFFD, 0xBFFD)
  # from affecting ULA border/beeper registers.
  def write(port : UInt16, value : UInt8) : Nil
    port_decode = port & 0xC002

    # AY register select: port 0xFFFD (A15=1, A14=1, A1=0).
    if port_decode == 0xC000
      @ay.select_register(value)
    end

    # AY data write: port 0xBFFD (A15=1, A14=0, A1=0).
    if port_decode == 0x8000
      if cpu = @cpu
        @ay.write_register(cpu.tstates, value)
      end
    end

    # Paging control: port 0x7FFD. On 128K hardware the decode is lax (only A15=0, A1=0); on +3
    # hardware (ULAPlus3) the decode is stricter (A15=0, A14=1, A1=0) so that 0x1FFD writes don't
    # also scramble 0x7FFD. Subclasses override `port_7ffd_decode_match?` to enforce the stricter
    # rule.
    if port_7ffd_decode_match?(port)
      @memory128k.write_port_7ffd(value)
    end

    super(port, value)
  end

  protected def port_7ffd_decode_match?(port : UInt16) : Bool
    (port & 0x8002) == 0
  end

  # Reads from an I/O port. Intercepts AY register read on port 0xFFFD,
  # otherwise delegates to the parent ULA (keyboard on port 0xFE).
  def read(port : UInt16) : UInt8
    # AY register read: port 0xFFFD.
    if (port & 0xC002) == 0xC000
      @on_io_read.try &.call(port)
      return @ay.read_register
    end
    super(port)
  end

  # The value `read` returns for `port`, without firing the debugger hook.
  def peek(port : UInt16) : UInt8
    return @ay.read_register if (port & 0xC002) == 0xC000
    super(port)
  end

  # Begins a new frame. Forwards to both the parent ULA (beeper/border)
  # and the AY chip (clears register transitions).
  def begin_frame(tstates : Int64) : Nil
    super(tstates)
    @ay.begin_frame
  end

  # Renders a range of columns from the correct screen page. When the shadow screen is selected
  # (page 7), reads directly from that page. Otherwise delegates to the parent (which reads via
  # address-space from page 5).
  def render_scanline_columns(y : Int32, from_col : Int32, to_col : Int32) : Nil
    if @memory128k.screen_page == 5_u8
      super(y, from_col, to_col)
    else
      render_columns_from_page(7_u8, y, from_col, to_col)
    end
  end

  # Floating-bus pixel/attr reads must come from whichever page the ULA is currently scanning out -
  # page 5 normally, page 7 when the shadow screen bit is set in port 0x7FFD. Software that polls
  # `IN A,(#FF)` while drawing into the back buffer expects the value to reflect the *displayed*
  # page.

  protected def read_pixel_byte(line : Int32, col : Int32) : UInt8
    page = @memory128k.screen_page
    line_offset = (((line & 0xC0) << 5) | ((line & 0x07) << 8) | ((line & 0x38) << 2)).to_u16
    @memory128k.read_page(page, line_offset &+ col.to_u16)
  end

  protected def read_attr_byte(line : Int32, col : Int32) : UInt8
    page = @memory128k.screen_page
    attr_offset = (0x1800 + (line >> 3) * 32).to_u16
    @memory128k.read_page(page, attr_offset &+ col.to_u16)
  end

  # Renders a range of columns from a specific RAM page using direct page access. The display file
  # occupies offsets 0x0000-0x17FF within the page, and attributes occupy 0x1800-0x1AFF - the same
  # layout as the 48K, but relative to the page base rather than absolute address 0x4000.
  private def render_columns_from_page(page : UInt8, y : Int32, from_col : Int32, to_col : Int32) : Nil
    # Display file offset within the page (same interleaved layout as 48K).
    line_offset = (((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2)).to_u16

    # Attribute offset within the page (0x5800 - 0x4000 = 0x1800).
    attr_offset = (0x1800 + (y >> 3) * 32).to_u16

    (from_col..to_col).each do |col|
      pixels = @memory128k.read_page(page, line_offset &+ col.to_u16)
      attr = @memory128k.read_page(page, attr_offset &+ col.to_u16)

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
end
