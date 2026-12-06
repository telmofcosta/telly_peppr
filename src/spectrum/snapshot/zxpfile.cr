# .zxp: the ZX-Poly snapshot of the reference emulator (raydac/zxpoly).
#
# There is no written specification of the format. The layout below is taken from the reference
# implementation: the JBBP description
# zxpoly-emul/src/jbbp/snapshots/zxp/com.igormaznitsa.zxpoly.formats.ZXPParser.jbbp, and
# FormatZXP.java / ZxPolyModule.java for what each field means. All multi-byte fields are
# big-endian (the JBBP default).
#
#   offset  size        field
#   0       4           magic 0xC0BA0100
#   4       4           flags (not read by the reference loader; meaning unknown)
#   8       1           #3D00
#   9       1           #FE (the reference loader applies bits 2-0, the border)
#   10      4 x 5       per CPU 0-3: #7FFD, R0, R1, R2, R3
#   30      11 x 4 x 2  per register, CPU 0-3: AF, AF', BC, BC', DE, DE', HL, HL', IX, IY, IR (I high)
#   118     4           IM per CPU
#   122     4           IFF1 per CPU (0 = false)
#   126     4           IFF2 per CPU
#   130     4 x 2       PC per CPU
#   138     4 x 2       SP per CPU
#   146     ...         per CPU 0-3: page count (1 byte), then per page its index (1 byte) and
#                       16384 bytes. Page index i is the 16 KB at the module's heap base + i x 16 KB,
#                       so it is RAM bank i of that module.
module Spectrum::Snapshot::ZxpFile
  MAGIC       = 0xC0BA0100_u32
  HEADER_SIZE =            146
  PAGE_SIZE   =          16384

  struct Cpu
    getter port_7ffd : UInt8
    getter r : StaticArray(UInt8, 4)
    getter af : UInt16, af_alt : UInt16, bc : UInt16, bc_alt : UInt16
    getter de : UInt16, de_alt : UInt16, hl : UInt16, hl_alt : UInt16
    getter ix : UInt16, iy : UInt16, ir : UInt16
    getter im : UInt8
    getter? iff1 : Bool
    getter? iff2 : Bool
    getter pc : UInt16, sp : UInt16
    getter pages : Array({Int32, Bytes})

    def initialize(@port_7ffd, @r, @af, @af_alt, @bc, @bc_alt, @de, @de_alt, @hl, @hl_alt,
                   @ix, @iy, @ir, @im, @iff1, @iff2, @pc, @sp, @pages)
    end
  end

  record Image, flags : UInt32, port_3d00 : UInt8, port_fe : UInt8, cpus : Array(Cpu)

  def self.parse(data : Bytes) : Image
    if data.size < HEADER_SIZE
      raise ArgumentError.new(".zxp is #{data.size} bytes, shorter than its #{HEADER_SIZE}-byte header")
    end
    magic = u32(data, 0)
    raise ArgumentError.new("not a .zxp file (magic 0x#{magic.to_s(16).upcase})") unless magic == MAGIC

    pos = HEADER_SIZE
    cpus = Array(Cpu).new(4) do |k|
      ports = 10 + k * 5
      reg = ->(n : Int32) { u16(data, 30 + n * 8 + k * 2) }
      raise ArgumentError.new(".zxp ends before the page count of CPU #{k}") if pos >= data.size
      count = data[pos].to_i32
      pos += 1
      pages = Array({Int32, Bytes}).new(count) do
        raise ArgumentError.new(".zxp ends inside a page of CPU #{k}") if pos + 1 + PAGE_SIZE > data.size
        index = data[pos].to_i32
        raise ArgumentError.new(".zxp page index #{index} of CPU #{k} is not a bank 0-7") if index > 7
        page = data[pos + 1, PAGE_SIZE]
        pos += 1 + PAGE_SIZE
        {index, page}
      end
      r = StaticArray(UInt8, 4).new { |i| data[ports + 1 + i] }
      Cpu.new(data[ports], r, reg.call(0), reg.call(1), reg.call(2), reg.call(3), reg.call(4),
        reg.call(5), reg.call(6), reg.call(7), reg.call(8), reg.call(9), reg.call(10),
        data[118 + k], data[122 + k] != 0, data[126 + k] != 0,
        u16(data, 130 + k * 2), u16(data, 138 + k * 2), pages)
    end
    raise ArgumentError.new(".zxp has #{data.size - pos} bytes after the last page") if pos != data.size
    Image.new(u32(data, 4), data[8], data[9], cpus)
  end

  def self.load(path : String, board : Spectrum::ZxPoly::Board) : Image
    image = parse(File.read(path).to_slice)
    apply(image, board)
    image
  end

  # Puts the machine in the snapshot's state, as the reference loader does: system reset, then the
  # ports, registers and pages of each CPU, then #3D00 and the border. The format stores no frame
  # position; the caller starts the CPUs at a frame boundary.
  def self.apply(image : Image, board : Spectrum::ZxPoly::Board) : Nil
    board.reset
    image.cpus.each_with_index do |saved, k|
      m = board.modules[k]
      m.port_7ffd = saved.port_7ffd
      m.r0, m.r1, m.r2, m.r3 = saved.r[0], saved.r[1], saved.r[2], saved.r[3]
      saved.pages.each do |(index, page)|
        cell = Spectrum::ZxPoly::Board.cell(m.r0, index, 0)
        if cell < 0
          raise ArgumentError.new(".zxp page #{index} of CPU #{k} lies outside the 512 KB heap")
        end
        page.copy_to(board.heap[cell, PAGE_SIZE])
      end
      cpu = board.cpu(k)
      cpu.af = saved.af
      cpu.af_shadow = saved.af_alt
      cpu.b_shadow, cpu.c_shadow = (saved.bc_alt >> 8).to_u8, (saved.bc_alt & 0xFF).to_u8
      cpu.d_shadow, cpu.e_shadow = (saved.de_alt >> 8).to_u8, (saved.de_alt & 0xFF).to_u8
      cpu.h_shadow, cpu.l_shadow = (saved.hl_alt >> 8).to_u8, (saved.hl_alt & 0xFF).to_u8
      cpu.bc = saved.bc
      cpu.de = saved.de
      cpu.hl = saved.hl
      cpu.ix = saved.ix
      cpu.iy = saved.iy
      cpu.i = (saved.ir >> 8).to_u8
      cpu.r = (saved.ir & 0xFF).to_u8
      cpu.im = saved.im
      cpu.iff1 = saved.iff1?
      cpu.iff2 = saved.iff2?
      cpu.pc = saved.pc
      cpu.sp = saved.sp
    end
    board.port_3d00 = image.port_3d00
    board.ula.border_color = image.port_fe & 7
  end

  private def self.u16(data : Bytes, at : Int32) : UInt16
    (data[at].to_u16 << 8) | data[at + 1].to_u16
  end

  private def self.u32(data : Bytes, at : Int32) : UInt32
    (data[at].to_u32 << 24) | (data[at + 1].to_u32 << 16) | (data[at + 2].to_u32 << 8) | data[at + 3].to_u32
  end
end
