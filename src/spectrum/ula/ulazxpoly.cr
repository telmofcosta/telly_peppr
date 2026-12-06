# The ZX-Poly ULA and video combiner (ZXPOLY.MD sections 14 and 15).
#
# The shared peripherals of the board live here: port #FE (keyboard, border, beeper, tape), the
# Kempston joystick and the AY. A port access carries the CPU that makes it, so beeper, AY and tape
# timing use that CPU's T-state counter.
#
# The picture is the 128K composite (320x240) at twice the size, 640x480: the paper is scanned as
# 512x384 (section 14). The beam painter of ULA48K decides when each border slice and each paper
# cell is painted, with the 128K timing; this class paints them into the 640x480 picture with the
# mode table of section 14 and the specification's palette.
class Spectrum::ULA::ULAZxPoly < Spectrum::ULA::ULA48K
  SCALE         = 2
  PICTURE_W     = 320 * SCALE
  PICTURE_H     = 240 * SCALE
  PICTURE_PAPER = {x: 32 * SCALE, y: 24 * SCALE}

  # Section 14: a normal component is 0x00 or 0xBE, a bright one 0x00 or 0xFF; bright black is
  # black. Index = colour bits (bit 0 blue, 1 red, 2 green) + 8 when bright.
  PALETTE_ZXPOLY = begin
    colours = StaticArray({UInt8, UInt8, UInt8}, 16).new({0_u8, 0_u8, 0_u8})
    16.times do |i|
      level = i >= 8 ? 0xFF_u8 : 0xBE_u8
      colours[i] = {(i & 2) != 0 ? level : 0_u8, (i & 4) != 0 ? level : 0_u8, (i & 1) != 0 ? level : 0_u8}
    end
    colours
  end

  getter ay : Spectrum::Audio::AY = Spectrum::Audio::AY.new

  # The 640x480 RGB24 picture: border and 512x384 paper.
  getter picture : Bytes = Bytes.new(PICTURE_W * PICTURE_H * 3, 0_u8)

  @board : Spectrum::ZxPoly::Board

  def initialize(@board : Spectrum::ZxPoly::Board)
    super(@board.modules[0].memory.as(Z80::MemoryBus), beam_painter: true)
    @mixer.ay = @ay
    @frame_tstates = Spectrum::ZxPoly::Board::FRAME_TSTATES.to_i32
    @line_tstates = 228
    @display_start_tstate = 14362
    @machine_clock_hz = Spectrum::ZxPoly::Board::CLOCK_HZ
    @int_pulse_t = Spectrum::ZxPoly::Board::INT_PULSE_T
    self.cpu = @board.cpu(0)
  end

  def begin_frame(tstates : Int64) : Nil
    super(tstates)
    @ay.begin_frame
  end

  # An IN from a #FE port by `cpu`: keyboard rows, and the EAR input at that CPU's T-state.
  def read_from(cpu : Z80::CPU, port : UInt16) : UInt8
    with_cpu(cpu) { peek(port) }
  end

  # An OUT to a #FE port by `cpu`: border, beeper and tape out at that CPU's T-state.
  def write_from(cpu : Z80::CPU, port : UInt16, value : UInt8) : Nil
    with_cpu(cpu) { write(port, value) }
  end

  private def with_cpu(cpu : Z80::CPU, &)
    saved = @cpu
    @cpu = cpu
    begin
      yield
    ensure
      @cpu = saved
    end
  end

  # Floating-bus and legacy-painter reads see module 0's screen.
  protected def read_pixel_byte(line : Int32, col : Int32) : UInt8
    @board.screen_byte(0, pixel_offset(line) + col)
  end

  protected def read_attr_byte(line : Int32, col : Int32) : UInt8
    @board.screen_byte(0, 0x1800 + (line >> 3) * 32 + col)
  end

  @[AlwaysInline]
  private def pixel_offset(line : Int32) : Int32
    ((line & 0xC0) << 5) | ((line & 0x07) << 8) | ((line & 0x38) << 2)
  end

  # The border is one latch, #FE bits 2-0, in the eight normal colours, around every mode.
  protected def paint_border_pair(fb : Bytes, x : Int32, y : Int32, width : Int32,
                                  r : UInt8, g : UInt8, b : UInt8) : Nil
    rgb = PALETTE_ZXPOLY[@border_color & 7]
    px = x * SCALE
    py = y * SCALE
    SCALE.times do |row|
      o = ((py + row) * PICTURE_W + px) * 3
      (2 * SCALE).times do
        @picture[o] = rgb[0]; @picture[o + 1] = rgb[1]; @picture[o + 2] = rgb[2]
        o += 3
      end
    end
  end

  # Paints the source pixels of paper cell `cell_n` on composite row `y`, from pixel pair
  # `start_pair` on, each as a 2x2 block chosen by the mode table of section 14.
  protected def paint_paper_cell(fb : Bytes, cell_n : Int32, y : Int32, start_pair : Int32,
                                 width : Int32, paper_x_start : Int32, paper_y_start : Int32) : Nil
    line = y - paper_y_start
    pix = pixel_offset(line) + cell_n
    attr_at = 0x1800 + (line >> 3) * 32 + cell_n
    mode = @board.video_mode
    s0 = @board.screen_byte(0, pix)
    s1 = @board.screen_byte(1, pix)
    s2 = @board.screen_byte(2, pix)
    s3 = @board.screen_byte(3, pix)
    a0 = @board.screen_byte(0, attr_at)
    a1 = @board.screen_byte(1, attr_at)
    a2 = @board.screen_byte(2, attr_at)
    a3 = @board.screen_byte(3, attr_at)
    phase = @flash_state

    (start_pair * 2...8).each do |bit|
      mask = 0x80_u8 >> bit
      b0 = (s0 & mask) != 0
      b1 = (s1 & mask) != 0
      b2 = (s2 & mask) != 0
      b3 = (s3 & mask) != 0
      case mode
      when 0..3
        attr, set = case mode
                    when 0 then {a0, b0}
                    when 1 then {a1, b1}
                    when 2 then {a2, b2}
                    else        {a3, b3}
                    end
        a = b = c = d = shown(attr, set, phase)
      when 4
        a = b = c = d = zxpoly_index(b0, b1, b2, b3)
      when 5
        a = shown(a0, b0, phase)
        b = shown(a1, b1, phase)
        c = shown(a2, b2, phase)
        d = shown(a3, b3, phase)
      when 6
        if ink(a0) == paper(a0)
          a = b = c = d = ink(a0)
        else
          a = b = c = d = zxpoly_index(b0, b1, b2, b3)
        end
      else # 7
        if (a0 & 0x80) == 0
          a = shown(a0, b0, false)
          b = shown(a0, b1, false)
          c = shown(a0, b2, false)
          d = shown(a0, b3, false)
        elsif ink(a0) == paper(a0)
          a = b = c = d = ink(a0)
        else
          a = b = c = d = zxpoly_index(b0, b1, b2, b3)
        end
      end
      put_block((paper_x_start + cell_n * 8 + bit) * SCALE, y * SCALE, a, b, c, d)
    end
  end

  # index = (CPU3 << 3) | (CPU0 << 2) | (CPU1 << 1) | CPU2: CPU0 green, CPU1 red, CPU2 blue,
  # CPU3 bright.
  @[AlwaysInline]
  private def zxpoly_index(b0 : Bool, b1 : Bool, b2 : Bool, b3 : Bool) : Int32
    (b3 ? 8 : 0) | (b0 ? 4 : 0) | (b1 ? 2 : 0) | (b2 ? 1 : 0)
  end

  @[AlwaysInline]
  private def ink(attr : UInt8) : Int32
    ((attr & 0x07) | ((attr & 0x40) >> 3)).to_i32
  end

  @[AlwaysInline]
  private def paper(attr : UInt8) : Int32
    (((attr >> 3) & 0x07) | ((attr & 0x40) >> 3)).to_i32
  end

  # The colour of a pixel with bitmap bit `set` under `attr`: ink or paper, exchanged when the
  # flash bit is set and `phase` is in its swapped half.
  @[AlwaysInline]
  private def shown(attr : UInt8, set : Bool, phase : Bool) : Int32
    swap = phase && (attr & 0x80) != 0
    set != swap ? ink(attr) : paper(attr)
  end

  # Writes the 2x2 block at picture (x, y): A top left, B top right, C bottom left, D bottom right.
  @[AlwaysInline]
  private def put_block(x : Int32, y : Int32, a : Int32, b : Int32, c : Int32, d : Int32) : Nil
    put_pixel(x, y, a)
    put_pixel(x + 1, y, b)
    put_pixel(x, y + 1, c)
    put_pixel(x + 1, y + 1, d)
  end

  @[AlwaysInline]
  private def put_pixel(x : Int32, y : Int32, index : Int32) : Nil
    rgb = PALETTE_ZXPOLY[index]
    o = (y * PICTURE_W + x) * 3
    @picture[o] = rgb[0]; @picture[o + 1] = rgb[1]; @picture[o + 2] = rgb[2]
  end
end
