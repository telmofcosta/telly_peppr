# EmuZWin .ezx package: a snapshot with its Spec256 colour in one file.
#
# The file is "EZX" followed by blocks, each a little-endian u32 length and a
# UCL NRV2E-8 stream of at most 512 KiB; the blocks joined give the image,
# which starts with "Emuz" (a file that is already "Emuz..." is the image
# itself). See documentation/file_formats/spec256.md.
module Spectrum::Spec256::Ezx
  MAGIC             = "Emuz"
  PACKED_MAGIC      = "EZX"
  ROM_SIZE          = 0x4000
  RAM_BANKS         =      8
  BANK_SIZE         = 0x4000
  ROM_AT            =      4
  RAM_AT            = ROM_AT + 2 * ROM_SIZE
  LOCK_AT           = RAM_AT + RAM_BANKS * BANK_SIZE
  STATE_AT          = LOCK_AT + 1
  STATE_SIZE        =     43
  FIXED_SIZE        = 163939
  ROM_COLOUR_BANK   =     17
  BACKGROUND_HEADER =      6

  # What an image holds, ready to load into a machine.
  class Image
    getter rom : Array(Bytes) # 2 ROM banks as stored (not used: the emulator has its own ROMs)
    getter ram : Array(Bytes) # 8 RAM banks
    getter? locked : Bool     # paging locked: a 48K game
    getter af : UInt16
    getter bc : UInt16
    getter de : UInt16
    getter hl : UInt16
    getter ix : UInt16
    getter iy : UInt16
    getter af_alt : UInt16
    getter bc_alt : UInt16
    getter de_alt : UInt16
    getter hl_alt : UInt16
    getter pc : UInt16
    getter sp : UInt16
    getter i : UInt8
    getter r : UInt8
    getter? iff1 : Bool
    getter? iff2 : Bool
    getter im : UInt8
    getter bank_c000 : UInt8
    getter video_bank : UInt8
    getter border : UInt8
    getter rom_select : UInt8 # 128K: which ROM is paged at 0x0000 (1 = 48K BASIC)
    # Colour of RAM banks 0-7 (16384 groups of 8 indices) and of the ROM (bank 17).
    getter colour_banks : Hash(Int32, Bytes)
    getter config_text : String
    # Backgrounds by number, each a 320x200 picture of palette indices.
    getter backgrounds : Hash(Int32, Bytes)

    def initialize(@rom, @ram, @locked, state : Bytes, @colour_banks, @config_text,
                   @backgrounds = {} of Int32 => Bytes)
      word = ->(at : Int32) { state[at].to_u16 | (state[at + 1].to_u16 << 8) }
      @af = word.call(0)
      @bc = word.call(2)
      @de = word.call(4)
      @hl = word.call(6)
      @ix = word.call(8)
      @iy = word.call(10)
      @af_alt = word.call(12)
      @bc_alt = word.call(14)
      @de_alt = word.call(16)
      @hl_alt = word.call(18)
      @pc = word.call(20)
      @sp = word.call(22)
      @i = state[24]
      @r = state[25]
      @iff1 = state[27] != 0
      @iff2 = state[28] != 0
      @im = state[30] & 3
      @bank_c000 = state[36]
      @video_bank = state[37]
      @border = state[38] & 7
      @rom_select = state[39] & 1
    end
  end

  def self.load(path : String) : Image
    parse(unpack(File.read(path).to_slice))
  end

  # The image inside a file: decompresses the blocks of a packed file.
  def self.unpack(data : Bytes) : Bytes
    return data if data.size >= 4 && String.new(data[0, 4]) == MAGIC
    unless data.size >= 3 && String.new(data[0, 3]) == PACKED_MAGIC
      raise ArgumentError.new("not an EZX file")
    end

    image = IO::Memory.new
    pos = 3
    while pos < data.size
      raise ArgumentError.new("truncated EZX block header") if pos + 4 > data.size
      length = IO::ByteFormat::LittleEndian.decode(UInt32, data[pos, 4]).to_i
      pos += 4
      raise ArgumentError.new("bad EZX block length") if length == 0 || pos + length > data.size
      image.write(decompress(data[pos, length]))
      pos += length
    end
    bytes = image.to_slice
    unless bytes.size >= 4 && String.new(bytes[0, 4]) == MAGIC
      raise ArgumentError.new("the unpacked EZX does not start with Emuz")
    end
    bytes
  end

  def self.parse(image : Bytes) : Image
    raise ArgumentError.new("EZX image too short (#{image.size} bytes)") if image.size < FIXED_SIZE

    rom = Array(Bytes).new(2) { |bank| image[ROM_AT + bank * ROM_SIZE, ROM_SIZE].dup }
    ram = Array(Bytes).new(RAM_BANKS) { |bank| image[RAM_AT + bank * BANK_SIZE, BANK_SIZE].dup }
    banks, backgrounds, config = read_chunks(image)
    Image.new(rom, ram, image[LOCK_AT] != 0, image[STATE_AT, STATE_SIZE].dup, banks, config, backgrounds)
  end

  # The chunks after the fixed part: colour banks, backgrounds and the config.
  private def self.read_chunks(image : Bytes) : {Hash(Int32, Bytes), Hash(Int32, Bytes), String}
    banks = {} of Int32 => Bytes
    backgrounds = {} of Int32 => Bytes
    config = ""

    pos = FIXED_SIZE
    while pos < image.size
      raise ArgumentError.new("truncated EZX chunk header") if pos + 8 > image.size
      tag = String.new(image[pos, 4])
      size = IO::ByteFormat::LittleEndian.decode(UInt32, image[pos + 4, 4]).to_i
      pos += 8
      raise ArgumentError.new("truncated EZX chunk #{tag}") if pos + size > image.size
      data = image[pos, size]
      pos += size
      case tag
      when "GFXM"
        banks[data[0].to_i] = data[1, BANK_SIZE * 8].dup if size == 1 + BANK_SIZE * 8
      when "GFXC"
        config = String.new(data, "ISO-8859-1")
      when "GFXB"
        number, picture = read_background(data)
        backgrounds[number] = picture if picture
      end
    end
    {banks, backgrounds, config}
  end

  # A GFXB chunk: u16 number, u16 width, u16 height, then the 320x200 picture.
  private def self.read_background(data : Bytes) : {Int32, Bytes?}
    return {0, nil} if data.size < BACKGROUND_HEADER
    number, width, height = {0, 2, 4}.map { |position| data[position].to_i | (data[position + 1].to_i << 8) }
    valid = width == 320 && height == 200 && data.size == BACKGROUND_HEADER + 64000
    {number, valid ? data[BACKGROUND_HEADER, 64000].dup : nil}
  end

  # Decodes one UCL NRV2E-8 stream.
  # ameba:disable Metrics/CyclomaticComplexity
  def self.decompress(src : Bytes) : Bytes
    out = IO::Memory.new
    ip = 0
    bits = 0
    last_offset = 1_i64

    next_byte = -> {
      raise ArgumentError.new("NRV2E block ends too early") if ip >= src.size
      byte = src[ip].to_i
      ip += 1
      byte
    }
    next_bit = -> {
      if bits & 0x7F != 0
        bits *= 2
      else
        bits = next_byte.call * 2 + 1
      end
      (bits >> 8) & 1
    }

    loop do
      while next_bit.call == 1
        out.write_byte(next_byte.call.to_u8)
      end

      offset = 1_i64
      loop do
        offset = offset * 2 + next_bit.call
        break if next_bit.call == 1
        offset = (offset - 1) * 2 + next_bit.call
      end

      length = 0
      if offset == 2
        offset = last_offset
        length = next_bit.call
      else
        offset = (offset - 3) * 256 + next_byte.call
        break if offset == 0xFFFFFFFF_i64
        length = (offset & 1) ^ 1
        offset = (offset >> 1) + 1
        last_offset = offset
      end

      if length != 0
        length = 1 + next_bit.call
      elsif next_bit.call == 1
        length = 3 + next_bit.call
      else
        length = 1
        loop do
          length = length * 2 + next_bit.call
          break if next_bit.call == 1
        end
        length += 3
      end
      length += 1 if offset > 0x500

      written = out.pos
      raise ArgumentError.new("NRV2E reference before the start") if offset > written
      bytes = out.to_slice
      (length + 1).times do |step|
        out.write_byte(bytes[written - offset + step])
        bytes = out.to_slice
      end
    end

    raise ArgumentError.new("the NRV2E block leaves #{src.size - ip} bytes unused") unless ip == src.size
    out.to_slice
  end
end
