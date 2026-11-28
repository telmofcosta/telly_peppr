# The colour of every byte of RAM, one plane word per byte (see Plane), laid
# out like the machine's RAM pages end to end: offset = page * 16384 + offset
# in the page (48K: address - 0x4000). ROM has no entry here.
#
# It starts uncoloured (every plane equal to the byte), then a .GFX and any
# .GFn files are laid over it. They store every pixel's index literally: an
# uncoloured pixel is 0xFF where the bit is set and 0 where it is clear.
class Spectrum::Spec256::ColourMemory
  BANK_SIZE  = 0x4000
  PAGE_BYTES =  32768

  # The 48K ROM's character set: 0x3D00-0x3FFF.
  FONT_START = 0x3D00
  FONT_END   = 0x4000

  @words : Slice(UInt64)
  @rom_font : Slice(UInt64)? = nil

  def initialize(@words : Slice(UInt64))
  end

  # Every byte of `ram_pages` uncoloured.
  def self.uncoloured(ram_pages : Array(Bytes)) : ColourMemory
    words = Slice(UInt64).new(ram_pages.sum(&.size))
    offset = 0
    ram_pages.each do |page|
      page.each do |byte|
        words[offset] = Plane.replicate(byte)
        offset += 1
      end
    end
    new(words)
  end

  # Lays a .GFX over the colour: it colours the 48K at 0x4000-0xFFFF as
  # `memory` maps it now (for a 128K snapshot, the banks mapped when it was
  # taken).
  def load_gfx(gfx : Spectrum::Snapshot::GfxFile,
               memory : Spectrum::Memory::RamMapped) : Nil
    Spectrum::Snapshot::GfxFile::RAM_SIZE.times do |i|
      addr = (Spectrum::Snapshot::GfxFile::RAM_BASE + i).to_u16
      offset = memory.ram_offset(addr)
      @words[offset] = Plane.from_group(gfx.group(addr)) if offset >= 0
    end
  end

  # Lays a .GFn (the colour of RAM bank `bank`, 16384 groups of 8 indices).
  def load_bank(bank : Int, data : Bytes) : Nil
    load_at(bank * BANK_SIZE, data)
  end

  # Lays 16384 groups of 8 indices over the RAM from `offset` on.
  def load_at(offset : Int, data : Bytes) : Nil
    unless data.size == BANK_SIZE * 8
      raise ArgumentError.new("bank colour must be #{BANK_SIZE * 8} bytes, got #{data.size}")
    end
    BANK_SIZE.times { |i| @words[offset + i] = Plane.from_group(data[i * 8, 8]) }
  end

  # Colours the ROM's character set from a coloured ROM file (`raw` holds a
  # palette index per pixel for the 16 KB ROM, 8 bytes per ROM byte; a trailer
  # is ignored). `basic_rom` is the ROM itself: pixels whose bit is clear in it
  # (paper) with an index in `transparent` become 0. Does nothing when the
  # character set has no colour (all zeros), which is how a file with no
  # colouring looks.
  def load_rom_font(raw : Bytes, basic_rom : Bytes, transparent : Array(UInt8) = [] of UInt8) : Nil
    return unless raw.size >= 0x4000 * 8
    block = raw[FONT_START * 8, (FONT_END - FONT_START) * 8]
    return if block.all?(&.zero?)

    font = Slice(UInt64).new(FONT_END - FONT_START)
    font.size.times do |i|
      group = Bytes.new(8) { |bit| block[i * 8 + bit] }
      8.times do |bit|
        group[bit] = 0_u8 if (basic_rom[FONT_START + i] >> bit) & 1 == 0 && transparent.includes?(group[bit])
      end
      font[i] = Plane.from_group(group)
    end
    @rom_font = font
  end

  # The colour of the ROM byte at `address`, if it is a coloured character-set byte.
  def rom_font_word(address : UInt16) : UInt64?
    font = @rom_font
    return unless font && address >= FONT_START && address < FONT_END
    font[address - FONT_START]
  end

  # Turns the pixels whose index is in `indices` into index 0 where the real
  # byte (`ram_pages`, as laid out here) has the bit clear: paper pixels.
  def clear_paper(indices : Array(UInt8), ram_pages : Array(Bytes)) : Nil
    return if indices.empty?
    offset = 0
    ram_pages.each do |page|
      page.each do |byte|
        word = @words[offset]
        8.times do |bit|
          next if (byte >> bit) & 1 == 1 || !indices.includes?(Plane.index(word, bit))
          Plane::PLANES.times { |plane| word &= ~(1_u64 << (8 * plane + bit)) }
        end
        @words[offset] = word
        offset += 1
      end
    end
  end

  # The colour as raw bytes (8 per byte of RAM) in pages of 32 KiB, aliasing
  # the live memory, so the rewind ring can diff and patch it like RAM pages.
  # The ring's delta format needs each page under 64 KiB.
  def pages : Array(Bytes)
    all = Bytes.new(@words.to_unsafe.as(UInt8*), @words.size * 8)
    Array(Bytes).new(all.size // PAGE_BYTES) { |i| all[i * PAGE_BYTES, PAGE_BYTES] }
  end

  def read(offset : Int32) : UInt64
    @words[offset]
  end

  def write(offset : Int32, word : UInt64) : Nil
    @words[offset] = word
  end

  # Palette index of pixel bit `bit` (0 = rightmost) of the byte at `offset`.
  def index(offset : Int32, bit : Int) : UInt8
    Plane.index(@words[offset], bit)
  end
end
