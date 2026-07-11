# Extracts SCREEN$ data blocks from tape files (.tap and .tzx).
#
# Returns an array of 6912-byte raw screen dumps suitable for
# `Spectrum::ULA::ScreenRenderer.render`. Each element is the
# byte-for-byte payload of one candidate screen block from the tape.
#
# Strategy: collect every *data* block (flag byte >= 128) whose payload is
# exactly 6912 bytes - the size of a SCREEN$. This catches both the standard
# ROM scheme (a type-3 header followed by a 6912-byte data block) and the
# headerless 6912-byte blocks that custom loaders (Code Masters, etc.) push
# straight to the screen, which a header-based scan would miss. It can in
# principle pick up a non-screen block that happens to be exactly 6912 bytes,
# but those are rare and only ever cause a cosmetically-odd thumbnail.
module Spectrum::Tape::Thumbnail
  SCREEN_SIZE = 6912

  # A standard-block flag < 128 marks a header; >= 128 marks data. Only data
  # blocks carry pixel/attribute bytes, so headers are skipped.
  DATA_FLAG = 128

  # Returns all SCREEN$-sized dumps found in the given tape file. Returns an
  # empty array for non-tape files or files with no qualifying block. Raises
  # on I/O errors (callers that must not crash should rescue).
  def self.extract_screens(path : String) : Array(Bytes)
    case File.extname(path).downcase
    when ".tap" then screens_from_blocks(tap_blocks(path))
    when ".tzx" then screens_from_blocks(tzx_blocks(path))
    else             [] of Bytes
    end
  end

  # From a list of raw tape blocks (each: flag byte + payload + checksum byte),
  # returns the payloads of every data block whose payload is exactly a SCREEN$.
  private def self.screens_from_blocks(blocks : Array(Bytes)) : Array(Bytes)
    screens = [] of Bytes
    blocks.each do |block|
      next if block.size < 2 || block[0] < DATA_FLAG
      payload_size = block.size - 2
      screens << block[1, payload_size] if payload_size == SCREEN_SIZE
    end
    screens
  end

  # Raw tape blocks from a .tap: a linear scan of 2-byte length-prefixed
  # blocks. Stops cleanly at a truncated tail.
  private def self.tap_blocks(path : String) : Array(Bytes)
    data = File.read(path).to_slice
    blocks = [] of Bytes
    pos = 0
    while pos + 2 <= data.size
      block_len = data[pos].to_i32 | (data[pos + 1].to_i32 << 8)
      pos += 2
      break if block_len == 0 || pos + block_len > data.size
      blocks << data[pos, block_len]
      pos += block_len
    end
    blocks
  end

  # Raw tape blocks from a .tzx: TzxFile.load decodes the standard-speed data
  # blocks (and tolerates a truncated tail); we read their byte payloads.
  private def self.tzx_blocks(path : String) : Array(Bytes)
    Spectrum::Tape::TzxFile.load(path, is_48k: true).blocks.map(&.data)
  end
end
