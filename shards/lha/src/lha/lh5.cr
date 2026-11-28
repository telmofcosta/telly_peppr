# The -lh5- method: LZ77 with block-wise Huffman codes (a 16 KiB history).
module LHA::LH5
  # Offsets of the -lh5- method are coded with 4 bits (see Huffman tables below).
  OFFSET_BITS  =   4
  CODE_SYMBOLS = 510 # 256 literals and 254 copy lengths
  MIN_COPY     =   3

  # Decodes *data* to exactly *original_size* bytes. *history_bits* is the size
  # of the history window, 14 for -lh5-; a smaller window gives the same output
  # for data whose copies never reach further back.
  def self.decode(data : Bytes, original_size : Int32, history_bits : Int32 = 14) : Bytes
    output = Bytes.new(original_size)
    return output if original_size == 0
    reader = LHA::BitReader.new(data)
    history = Bytes.new(1 << history_bits, ' '.ord.to_u8)
    mask = history.size - 1
    out_pos = 0
    hist_pos = 0

    while out_pos < original_size
      commands = reader.read(16)
      temp = read_temp_table(reader)
      codes = read_code_table(reader, temp)
      offsets = read_offset_table(reader)
      commands.times do
        break if out_pos >= original_size
        symbol = codes.decode(reader)
        if symbol < 256
          output[out_pos] = symbol.to_u8
          history[hist_pos & mask] = symbol.to_u8
          out_pos += 1
          hist_pos += 1
        else
          length = symbol - 256 + MIN_COPY
          distance = read_distance(reader, offsets)
          source = hist_pos - distance - 1
          length.times do
            break if out_pos >= original_size
            byte = history[source & mask]
            output[out_pos] = byte
            history[hist_pos & mask] = byte
            out_pos += 1
            hist_pos += 1
            source += 1
          end
        end
      end
    end
    output
  end

  # A length: 3 bits, and while they are 7, one more for each 1 bit that follows.
  private def self.read_length(reader : LHA::BitReader) : Int32
    length = reader.read(3)
    if length == 7
      while reader.read(1) == 1
        length += 1
      end
    end
    length
  end

  private def self.read_temp_table(reader : LHA::BitReader) : LHA::Huffman
    count = reader.read(5)
    return LHA::Huffman.single(reader.read(5)) if count == 0
    lengths = Array(Int32).new
    while lengths.size < count
      lengths << read_length(reader)
      # After the third length, 2 bits give the number of zero lengths that follow.
      lengths.concat(Array.new(reader.read(2), 0)) if lengths.size == 3
    end
    LHA::Huffman.from_lengths(lengths.first(count))
  end

  private def self.read_code_table(reader : LHA::BitReader, temp : LHA::Huffman) : LHA::Huffman
    count = reader.read(9)
    return LHA::Huffman.single(reader.read(9)) if count == 0
    count = {count, CODE_SYMBOLS}.min
    lengths = Array(Int32).new
    while lengths.size < count
      code = temp.decode(reader)
      case code
      when 0 then lengths << 0
      when 1 then lengths.concat(Array.new(reader.read(4) + 3, 0))
      when 2 then lengths.concat(Array.new(reader.read(9) + 20, 0))
      else        lengths << code - 2
      end
    end
    LHA::Huffman.from_lengths(lengths.first(count))
  end

  private def self.read_offset_table(reader : LHA::BitReader) : LHA::Huffman
    count = reader.read(OFFSET_BITS)
    return LHA::Huffman.single(reader.read(OFFSET_BITS)) if count == 0
    LHA::Huffman.from_lengths(Array.new(count) { read_length(reader) })
  end

  # The code gives the number of bits of the distance: 0 and 1 stand for
  # themselves, and any other value n is a 1 followed by n - 1 more bits.
  private def self.read_distance(reader : LHA::BitReader, offsets : LHA::Huffman) : Int32
    bits = offsets.decode(reader)
    return bits if bits < 2
    (1 << (bits - 1)) + reader.read(bits - 1)
  end
end
