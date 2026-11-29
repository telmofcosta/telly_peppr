# ULAX video memory.
#
# Every pixel is one 16-bit word: 0GGGGGRRRRRBBBBB is a direct colour,
# 1nnnnnnnnnnnnnnn an index into the palette. The memory has two 352x256
# rasters (the pictures of the two ZX-128 screens), a pixel area holding one
# word per bit of the ten ZX-128 pages (eight RAM, two ROM), a command area
# holding one 16-bit point-machine command per byte of those pages, a 16K
# "dynamic" command page, and a 65536-word palette whose top address bit is the
# flash phase. See documentation/file_formats/ulax.md.
class Spectrum::Ulax::Vram
  RASTER_W    =    352
  RASTER_H    =    256
  PAPER_X     =     48
  PAPER_Y     =     32
  PAGES       =     10
  PAGE_BYTES  = 0x4000
  SCREEN_SIZE = 0x1800
  ATTR_SIZE   =  0x300

  TRANSPARENT  = 0xFFFF_u16
  FORCED_CLEAR = 0xFFFE_u16
  ZX_PAPER     = 0x8000_u16
  ZX_INK       = 0x8001_u16

  # Palette numbers of the attribute imitation: two per 8x8 cell, even for
  # paper and odd for ink.
  ATTR_BASE_SCREEN0 = 0x7000

  # Where the palette-index ring (dynamic sprite colours) starts.
  PALETTE_RING      = 0x7E00
  ATTR_BASE_SCREEN1 = 0x6000

  getter rasters : Array(Slice(UInt16))
  getter pixels : Slice(UInt16)
  getter commands : Slice(UInt16)
  getter dynamic : Slice(UInt16)
  getter palette : Slice(UInt16)
  getter attr_ink : Slice(UInt16)
  getter attr_paper : Slice(UInt16)
  getter active_ink_ref : Slice(UInt16)
  getter active_paper_ref : Slice(UInt16)
  getter border_ref : Slice(UInt16)

  def initialize
    @rasters = Array(Slice(UInt16)).new(2) { Slice(UInt16).new(RASTER_W * RASTER_H, TRANSPARENT) }
    @pixels = Slice(UInt16).new(PAGES * PAGE_BYTES * 8, ZX_PAPER)
    @commands = Slice(UInt16).new(PAGES * PAGE_BYTES, 0_u16)
    @dynamic = Slice(UInt16).new(PAGE_BYTES, 0_u16)
    @palette = Slice(UInt16).new(0x10000, 0_u16)
    @attr_ink = Slice(UInt16).new(16, 0_u16)
    @attr_paper = Slice(UInt16).new(16, 0_u16)
    @active_ink_ref = Slice(UInt16).new(16, 0_u16)
    @active_paper_ref = Slice(UInt16).new(16, 0_u16)
    @border_ref = Slice(UInt16).new(16, 0_u16)
    load_standard_colours
  end

  # GRB555 of a Spectrum colour number (0-7, plus 8 for bright).
  def self.standard_colour(number : Int32) : UInt16
    bright = number >= 8
    level = bright ? 31 : 26
    g = (number & 4) != 0 ? level : 0
    r = (number & 2) != 0 ? level : 0
    b = (number & 1) != 0 ? level : 0
    ((g << 10) | (r << 5) | b).to_u16
  end

  def self.rgb(word : UInt16) : {UInt8, UInt8, UInt8}
    g = (word >> 10) & 0x1F
    r = (word >> 5) & 0x1F
    b = word & 0x1F
    {((r << 3) | (r >> 2)).to_u8, ((g << 3) | (g >> 2)).to_u8, ((b << 3) | (b >> 2)).to_u8}
  end

  private def load_standard_colours : Nil
    16.times do |number|
      colour = Vram.standard_colour(number)
      @attr_ink[number] = colour
      @attr_paper[number] = colour
      @active_ink_ref[number] = colour
      @active_paper_ref[number] = colour
    end
    @active_ink_ref[8] = ZX_INK
    @active_paper_ref[8] = ZX_PAPER
    8.times { |number| @border_ref[number] = Vram.standard_colour(number) }
  end

  PAGE_CHUNK = 0x8000

  # The memory that changes while a game runs (rasters, pixel area, palette) as
  # raw bytes in 32 KiB pages aliasing the live memory, so the rewind ring can
  # diff and patch it like RAM pages (its delta format needs pages under 64 KiB).
  def pages : Array(Bytes)
    areas = [@rasters[0], @rasters[1], @pixels, @palette]
    areas.flat_map do |words|
      all = Bytes.new(words.to_unsafe.as(UInt8*), words.size * 2)
      Array(Bytes).new((all.size + PAGE_CHUNK - 1) // PAGE_CHUNK) do |i|
        start = i * PAGE_CHUNK
        all[start, Math.min(PAGE_CHUNK, all.size - start)]
      end
    end
  end

  # Index in a raster of pixel `bit` (7 is leftmost) of screen byte `offset`
  # of page 5 or 7, or -1 when the byte is not a screen pixel byte.
  def raster_index(page : Int32, offset : Int32, bit : Int32) : Int32
    return -1 unless (page == 5 || page == 7) && offset < SCREEN_SIZE
    y = ((offset >> 11) & 3) << 6 | ((offset >> 5) & 7) << 3 | ((offset >> 8) & 7)
    (PAPER_Y + y) * RASTER_W + PAPER_X + (offset & 31) * 8 + (7 - bit)
  end

  # Number of the 8x8 attribute cell the screen byte `offset` belongs to.
  def self.cell_of(offset : Int32) : Int32
    y = ((offset >> 11) & 3) << 6 | ((offset >> 5) & 7) << 3 | ((offset >> 8) & 7)
    (y >> 3) * 32 + (offset & 31)
  end

  def self.attr_base(page : Int32) : Int32
    page == 7 ? ATTR_BASE_SCREEN1 : ATTR_BASE_SCREEN0
  end

  # The word stored for pixel `bit` of byte `offset` of `page`, as the
  # hardware stores it: attribute imitation indices stay as they are.
  def raw_pixel(page : Int32, offset : Int32, bit : Int32) : UInt16
    index = raster_index(page, offset, bit)
    if index >= 0
      @rasters[page == 7 ? 1 : 0][index]
    else
      @pixels[(page * PAGE_BYTES + offset) * 8 + bit]
    end
  end

  # What a read cycle sees: the attribute imitation indices of the raster
  # become ZXPaper or ZXInk by parity.
  def pixel(page : Int32, offset : Int32, bit : Int32) : UInt16
    index = raster_index(page, offset, bit)
    return @pixels[(page * PAGE_BYTES + offset) * 8 + bit] if index < 0
    word = @rasters[page == 7 ? 1 : 0][index]
    attribute_index?(word) ? (word.odd? ? ZX_INK : ZX_PAPER) : word
  end

  private def attribute_index?(word : UInt16) : Bool
    word >= 0xE000_u16 && word < 0xF000_u16 || word >= 0xF000_u16 && word < 0xFFF0_u16
  end

  def set_raw_pixel(page : Int32, offset : Int32, bit : Int32, word : UInt16) : Nil
    index = raster_index(page, offset, bit)
    if index >= 0
      @rasters[page == 7 ? 1 : 0][index] = word
    else
      @pixels[(page * PAGE_BYTES + offset) * 8 + bit] = word
    end
  end

  # Stores one pixel word as a dux file gives it: on a screen raster ZXPaper
  # and ZXInk become the attribute imitation indices.
  def put_pixel(page : Int32, offset : Int32, bit : Int32, word : UInt16) : Nil
    if raster_index(page, offset, bit) >= 0 && (word == ZX_PAPER || word == ZX_INK)
      word = (0x8000 + Vram.attr_base(page) + 2 * Vram.cell_of(offset) + (word == ZX_INK ? 1 : 0)).to_u16
    end
    set_raw_pixel(page, offset, bit, word)
  end

  # Fills the pixel area (and the screen rasters) from Spectrum bytes: one
  # ZXPaper or ZXInk per bit, the state after plain Spectrum writes.
  def load_ram_page(page : Int32, bytes : Bytes) : Nil
    bytes.each_with_index do |byte, offset|
      write_byte(page, offset, byte)
    end
  end

  # The default (auto) write: eight ZXPaper/ZXInk pixels for `value`, then the
  # attribute colours when the byte is an attribute.
  def write_byte(page : Int32, offset : Int32, value : UInt8) : Nil
    pixels = StaticArray(UInt16, 8).new(ZX_PAPER)
    8.times { |k| pixels[7 - k] = (value >> k) & 1 == 1 ? ZX_INK : ZX_PAPER }
    write_octapixel(page, offset, pixels, true)
  end

  # Writes eight pixels (index 0 is the leftmost) to the byte `offset` of
  # `page`. On the screen rasters ZXPaper and ZXInk become attribute
  # imitation indices. A pixel equal to TRANSPARENT is skipped when
  # `transparency` is true; FORCED_CLEAR then writes TRANSPARENT.
  def write_octapixel(page : Int32, offset : Int32, pixels : StaticArray(UInt16, 8), transparency : Bool,
                      extended : Bool = true) : Nil
    on_raster = raster_index(page, offset, 7) >= 0
    cell_base = on_raster ? Vram.attr_base(page) + 2 * Vram.cell_of(offset) : 0
    8.times do |k|
      bit = 7 - k
      word = pixels[k]
      if transparency
        next if word == TRANSPARENT
        word = TRANSPARENT if word == FORCED_CLEAR
      end
      if on_raster
        word = (0x8000 + cell_base).to_u16 if word == ZX_PAPER
        word = (0x8000 + cell_base + 1).to_u16 if word == ZX_INK
      end
      set_raw_pixel(page, offset, bit, word)
    end
    update_attribute_palette(page, offset, pixels, extended) if page_attribute?(page, offset)
  end

  def page_attribute?(page : Int32, offset : Int32) : Bool
    (page == 5 || page == 7) && offset >= SCREEN_SIZE && offset < SCREEN_SIZE + ATTR_SIZE
  end

  # The four palette words of an attribute cell: ink, flash-ink, paper and
  # flash-paper, taken from the reference colours by the attribute byte the
  # eight pixels spell out (a ZXInk pixel is a 1 bit). Direct colours in the
  # pixels replace the reference colours.
  private def update_attribute_palette(page : Int32, offset : Int32, pixels : StaticArray(UInt16, 8),
                                       extended : Bool) : Nil
    attr = 0
    8.times { |k| attr |= 1 << (7 - k) if pixels[k] == ZX_INK }
    flash = (attr & 0x80) != 0
    bright = (attr & 0x40) != 0 ? 8 : 0
    paper_number = ((attr >> 3) & 7) | bright
    ink_number = (attr & 7) | bright
    ink = @attr_ink[ink_number]
    paper = @attr_paper[paper_number]
    flash_ink = flash ? @attr_ink[paper_number] : ink
    flash_paper = flash ? @attr_paper[ink_number] : paper

    if extended
      ink = pixels[5] if direct?(pixels[5])
      flash_ink = pixels[6] if direct?(pixels[6])
      paper = pixels[4] if direct?(pixels[4])
      flash_paper = pixels[3] if direct?(pixels[3])
    end

    n = Vram.attr_base(page) + 2 * (offset - SCREEN_SIZE)
    @palette[n] = paper
    @palette[n + 1] = ink
    @palette[0x8000 + n] = flash_paper
    @palette[0x8000 + n + 1] = flash_ink
  end

  private def direct?(word : UInt16) : Bool
    word & 0x8000_u16 == 0
  end
end
