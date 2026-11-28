# A prefix code built from code lengths. Codes are assigned shortest first,
# and in symbol order among codes of the same length.
class LHA::Huffman
  @single : Int32?
  @counts = Array(Int32).new
  @symbols = Array(Int32).new

  # A code of one symbol, which takes no bits.
  def self.single(symbol : Int32) : Huffman
    code = new
    code.set_single(symbol)
    code
  end

  # *lengths* has one entry per symbol; 0 means the symbol is not used.
  def self.from_lengths(lengths : Array(Int32)) : Huffman
    code = new
    code.set_lengths(lengths)
    code
  end

  protected def set_single(symbol : Int32) : Nil
    @single = symbol
  end

  protected def set_lengths(lengths : Array(Int32)) : Nil
    max = lengths.max? || 0
    @counts = Array.new(max + 1, 0)
    lengths.each { |length| @counts[length] += 1 if length > 0 }
    ordered = [] of Int32
    (1..max).each do |length|
      lengths.each_with_index { |symbol_length, symbol| ordered << symbol if symbol_length == length }
    end
    @symbols = ordered
  end

  def decode(reader : LHA::BitReader) : Int32
    if symbol = @single
      return symbol
    end
    code = 0
    first = 0
    index = 0
    (1...@counts.size).each do |length|
      code |= reader.read(1)
      count = @counts[length]
      if code - count < first
        return @symbols[index + (code - first)]
      end
      index += count
      first = (first + count) << 1
      code <<= 1
    end
    raise LHA::DataError.new("invalid code in compressed data")
  end
end
