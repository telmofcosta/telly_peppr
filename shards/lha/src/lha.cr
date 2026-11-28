require "./lha/version"
require "./lha/errors"
require "./lha/crc16"
require "./lha/bit_reader"
require "./lha/huffman"
require "./lha/lh5"
require "./lha/entry"

# Reader for LHA (.lzh) archives.
#
#     data = File.read("tune.lzh").to_slice
#     LHA.entries(data).each do |entry|
#       contents = LHA.extract(data, entry)
#     end
#
# Supported: header level 0, and the methods -lh0- (stored) and -lh5-.
# Other header levels and methods raise LHA::UnsupportedError.
module LHA
  # Whether *data* starts like an archive: a header length, a checksum and a
  # method name such as "-lh5-".
  def self.archive?(data : Bytes) : Bool
    data.size >= 22 && data[0] > 0 && data[2] == '-'.ord && data[6] == '-'.ord &&
      data[3] == 'l'.ord && (data[4] == 'h'.ord || data[4] == 'z'.ord)
  end

  # The entries of the archive, in order. The compressed data is not read.
  def self.entries(data : Bytes) : Array(Entry)
    result = Array(Entry).new
    pos = 0
    while pos < data.size && data[pos] != 0
      entry, pos = read_entry(data, pos)
      result << entry
    end
    result
  end

  # The uncompressed contents of *entry*. Raises DataError when the data is
  # damaged or, with *verify_crc*, when its CRC-16 differs from the header's.
  def self.extract(data : Bytes, entry : Entry, verify_crc : Bool = true) : Bytes
    packed = data[entry.data_offset, entry.compressed_size]
    contents = decode(entry.method, packed, entry.original_size)
    if verify_crc && crc16(contents) != entry.crc16
      raise DataError.new("CRC-16 mismatch in #{entry.name.inspect}")
    end
    contents
  end

  # The contents of the first entry: the usual case of an archive that wraps
  # a single file.
  def self.extract_first(data : Bytes, verify_crc : Bool = true) : Bytes
    entry = entries(data).first? || raise FormatError.new("the archive has no entries")
    extract(data, entry, verify_crc)
  end

  # Decodes a compressed stream that has no header, for example inside another
  # file format. *method* is "-lh0-" or "-lh5-".
  def self.decode(method : String, packed : Bytes, original_size : Int32) : Bytes
    case method
    when "-lh0-"
      raise DataError.new("stored data is shorter than the original size") if packed.size < original_size
      packed[0, original_size].dup
    when "-lh5-"
      LH5.decode(packed, original_size)
    else
      raise UnsupportedError.new("compression method #{method}")
    end
  end

  # Header level 0: header length, checksum, method, sizes, MS-DOS time,
  # attribute, level, name length, name, CRC-16.
  private def self.read_entry(data : Bytes, pos : Int32) : {Entry, Int32}
    raise FormatError.new("header at #{pos} is cut short") if pos + 22 > data.size
    level = data[pos + 20]
    raise UnsupportedError.new("header level #{level}") unless level == 0
    length = data[pos + 0].to_i32
    total = length + 2
    name_length = data[pos + 21].to_i32
    if length < 22 + name_length || pos + total > data.size
      raise FormatError.new("header at #{pos} is cut short")
    end
    checksum = data[pos + 2, length].sum(0) & 0xFF
    raise FormatError.new("header checksum mismatch at #{pos}") unless checksum == data[pos + 1]

    method = String.new(data[pos + 2, 5])
    compressed = u32(data, pos + 7)
    original = u32(data, pos + 11)
    name = String.new(data[pos + 22, name_length])
    crc = (data[pos + 22 + name_length].to_u16) | (data[pos + 23 + name_length].to_u16 << 8)
    data_offset = pos + total
    if compressed > Int32::MAX || original > Int32::MAX || data_offset + compressed > data.size
      raise FormatError.new("data of #{name.inspect} is cut short")
    end
    entry = Entry.new(method, name, compressed.to_i32, original.to_i32, crc, dos_time(u32(data, pos + 15)), data_offset)
    {entry, data_offset + compressed.to_i32}
  end

  private def self.u32(data : Bytes, pos : Int32) : UInt32
    data[pos].to_u32 | (data[pos + 1].to_u32 << 8) | (data[pos + 2].to_u32 << 16) | (data[pos + 3].to_u32 << 24)
  end

  # Bits 31-25 year - 1980, 24-21 month, 20-16 day, 15-11 hour, 10-5 minute,
  # 4-0 second / 2.
  private def self.dos_time(value : UInt32) : Time?
    Time.utc(((value >> 25) + 1980).to_i32, ((value >> 21) & 0xF).to_i32, ((value >> 16) & 0x1F).to_i32,
      ((value >> 11) & 0x1F).to_i32, ((value >> 5) & 0x3F).to_i32, ((value & 0x1F) * 2).to_i32)
  rescue ArgumentError
    nil
  end
end
