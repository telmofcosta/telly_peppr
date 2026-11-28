# One file in an archive, as its header describes it.
struct LHA::Entry
  # The compression method as stored, for example "-lh5-".
  getter method : String
  # The file name as stored (a path, using "/" or "\" as the writer chose). Empty when none.
  getter name : String
  getter compressed_size : Int32
  getter original_size : Int32
  # CRC-16 of the uncompressed contents, as stored in the header.
  getter crc16 : UInt16
  # Modification time stored in the header, or nil when it is not a valid date.
  # The header holds a local MS-DOS date and time with no time zone; it is
  # returned as if it were UTC.
  getter time : Time?
  # Where the compressed data starts in the archive.
  getter data_offset : Int32

  def initialize(@method : String, @name : String, @compressed_size : Int32, @original_size : Int32,
                 @crc16 : UInt16, @time : Time?, @data_offset : Int32)
  end
end
