# A .dux driver file: text made of hexadecimal numbers and comments that fills
# ULAX memory (point-machine commands, pixel words, the palette, reference
# colours). The format is described in documentation/file_formats/ulax.md.
class Spectrum::Ulax::Dux
  # Reads and writes ULAX memory through dux addresses.
  private struct Address
    getter text : String
    getter kind : Int32
    getter page : Int32
    getter low : Int32

    def initialize(@text : String)
      @kind = @text[0].to_i(16)
      @page = @text[1].to_i(16)
      @low = @text[2, 4].to_i(16)
    end

    def with_first_digit(digit : Char) : Address
      Address.new("#{digit}#{@text[1..]}")
    end

    # Pixel number within the byte run for the pixel-memory types: the three low
    # bits of the first digit.
    def sub_pixel : Int32
      @kind >= 8 ? @kind - 8 : 0
    end
  end

  getter warnings : Array(String) = [] of String

  def initialize(@vram : Vram)
    @table = Array(UInt16).new(256, &.to_u16)
  end

  # Applies the text of a .dux file to the video memory.
  # ameba:disable Metrics/CyclomaticComplexity
  def load(text : String) : Nil
    dest : Address? = nil
    source : Address? = nil
    offset = 0

    text.each_line do |line|
      line.split(/\s+/, remove_empty: true) do |token|
        number = parse_number(token)
        break unless number
        negative, digits = number
        significant = digits.lstrip('0')

        if significant.size >= 6
          address = Address.new(digits[-6..])
          if negative
            if d = dest
              store(d, offset, read(address, 0))
              offset += 1
            end
          elsif dest && offset == 0 && source.nil?
            source = address
          else
            dest = address
            offset = 0
            source = nil
          end
        elsif significant.size == 5
          if d = dest
            replaced = d.with_first_digit(significant[0])
            dest = replaced
            store(replaced, 0, significant[1..].to_i(16))
            offset = 1
          end
        else
          value = significant.empty? ? 0 : significant.to_i(16)
          if (src = source) && (d = dest)
            count = negative ? value * 8 : value
            count.times { |i| store(d, offset + i, read(src, i)) }
            offset += count
            source = nil
          elsif negative
            offset += value
          elsif d = dest
            store(d, offset, d.kind >= 8 && value <= 0xFF ? @table[value].to_i : value)
            offset += 1
          end
        end
      end
    end
  end

  # {negative, digits} for a token that is a hexadecimal number, else nil (the
  # token starts a comment).
  private def parse_number(token : String) : {Bool, String}?
    negative = token.starts_with?('-')
    digits = negative ? token[1..] : token
    return if digits.empty?
    return unless digits.each_char.all? { |char| char.ascii_number? || ('a' <= char.downcase <= 'f') }
    {negative, digits}
  end

  # Page and offset of byte `k` after the address `low` with page digit `page`.
  def self.locate(page : Int32, low : Int32, k : Int32) : {Int32, Int32}
    if low < 0x4000
      offset = low + k
      page += offset // 0x4000
      {page % Vram::PAGES, offset % 0x4000}
    else
      a = low + k
      if a < 0x8000
        {5, a - 0x4000}
      elsif a < 0xC000
        {2, a - 0x8000}
      elsif a < 0x10000
        {page % Vram::PAGES, a - 0xC000}
      else
        {8 + ((a - 0x10000) >> 14) % 2, (a - 0x10000) & 0x3FFF}
      end
    end
  end

  private def store(address : Address, n : Int32, value : Int32) : Nil
    word = value.to_u16
    case address.kind
    when 1
      page, offset = Dux.locate(address.page, address.low, n)
      @vram.commands[page * Vram::PAGE_BYTES + offset] = word
    when 7
      store_special(address, n, word)
    when 8..15
      pixel = address.sub_pixel + n
      page, offset = Dux.locate(address.page, address.low, pixel >> 3)
      @vram.put_pixel(page, offset, 7 - (pixel & 7), word)
    else
      @warnings << "unsupported dux address #{address.text}"
    end
  end

  private def read(address : Address, n : Int32) : Int32
    case address.kind
    when 1
      page, offset = Dux.locate(address.page, address.low, n)
      @vram.commands[page * Vram::PAGE_BYTES + offset].to_i
    when 7
      read_special(address, n)
    when 8..15
      pixel = address.sub_pixel + n
      page, offset = Dux.locate(address.page, address.low, pixel >> 3)
      @vram.raw_pixel(page, offset, 7 - (pixel & 7)).to_i
    else
      0
    end
  end

  # Memory type 7: the second digit picks the area.
  private def store_special(address : Address, n : Int32, word : UInt16) : Nil
    case address.page
    when 0
      @vram.palette[(address.low + n) & 0xFFFF] = word
    when 0xA
      reference(address, @vram.attr_paper, @vram.attr_ink)[(address.low + n) & 0xF] = word
    when 0xB
      @vram.border_ref[(address.low + n) & 0xF] = word
    when 0xC
      reference(address, @vram.active_paper_ref, @vram.active_ink_ref)[(address.low + n) & 0xF] = word
    when 0xD
      @vram.dynamic[(address.low + n) & 0x3FFF] = word
    when 0xE
      @table[(address.low + n) & 0xFF] = word
    when 0xF
    else
      @warnings << "unsupported dux address #{address.text}"
    end
  end

  private def read_special(address : Address, n : Int32) : Int32
    case address.page
    when 0
      @vram.palette[(address.low + n) & 0xFFFF].to_i
    when 0xA
      reference(address, @vram.attr_paper, @vram.attr_ink)[(address.low + n) & 0xF].to_i
    when 0xB
      @vram.border_ref[(address.low + n) & 0xF].to_i
    when 0xC
      reference(address, @vram.active_paper_ref, @vram.active_ink_ref)[(address.low + n) & 0xF].to_i
    when 0xD
      @vram.dynamic[(address.low + n) & 0x3FFF].to_i
    when 0xE
      @table[(address.low + n) & 0xFF].to_i
    else
      0
    end
  end

  # The paper table when the three digits after the table digit are zero,
  # otherwise the ink table.
  private def reference(address : Address, paper : Slice(UInt16), ink : Slice(UInt16)) : Slice(UInt16)
    (address.low & 0xFFF0) == 0 ? paper : ink
  end
end
