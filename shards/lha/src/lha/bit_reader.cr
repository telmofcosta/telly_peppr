# Reads bits most significant bit first.
class LHA::BitReader
  @data : Bytes
  @pos = 0
  @buffer = 0_u32
  @count = 0

  def initialize(@data : Bytes)
  end

  # The next *n* bits (0 to 16) as a number.
  def read(n : Int32) : Int32
    return 0 if n == 0
    while @count < n
      raise LHA::DataError.new("compressed data ends early") if @pos >= @data.size
      @buffer = (@buffer << 8) | @data[@pos]
      @pos += 1
      @count += 8
    end
    @count -= n
    value = (@buffer >> @count) & ((1_u32 << n) - 1)
    @buffer &= (1_u32 << @count) - 1
    value.to_i32
  end
end
