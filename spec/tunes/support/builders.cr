require "compress/gzip"
require "lha"

# Builds music files byte by byte for the specs, from the layouts in
# documentation/file_formats/ay_music/.
module TunesSpec
  # Collects bits, most significant first.
  class BitSink
    @bits = Array(Bool).new

    def put(value : Int, count : Int32) : Nil
      (count - 1).downto(0) { |i| @bits << (((value >> i) & 1) == 1) }
    end

    def bytes : Bytes
      Bytes.new((@bits.size + 7) // 8) do |index|
        (0...8).reduce(0) { |byte, bit| (byte << 1) | (@bits[index * 8 + bit]? == true ? 1 : 0) }.to_u8
      end
    end
  end

  # Packs *data* as an -lh5- stream with literals only: every byte value has a
  # code of 8 bits (its own value), so the code table lists 256 symbols of
  # length 8 and no copy is ever coded. Blocks hold at most 65535 bytes.
  def self.lh5(data : Bytes) : Bytes
    sink = BitSink.new
    pos = 0
    while pos < data.size
      count = {data.size - pos, 65535}.min
      sink.put(count, 16)
      sink.put(0, 5)   # temporary table: one symbol ...
      sink.put(10, 5)  # ... number 10, which stands for a length of 8
      sink.put(256, 9) # code table: 256 entries, each one decoded as that symbol
      sink.put(0, 4)   # offset table: one symbol ...
      sink.put(0, 4)   # ... number 0
      count.times { |i| sink.put(data[pos + i], 8) }
      pos += count
    end
    sink.bytes
  end

  # An LHA archive of one file (header level 0, method -lh5-), ended by the
  # zero byte. *damaged* overwrites the first two bytes and the low half of
  # the compressed size with "xx", as in the damaged files of the YM archive.
  def self.lzh(name : String, contents : Bytes, damaged : Bool = false) : Bytes
    packed = lh5(contents)
    body = IO::Memory.new
    body.write("-lh5-".to_slice)
    body.write_bytes(packed.size.to_u32, IO::ByteFormat::LittleEndian)
    body.write_bytes(contents.size.to_u32, IO::ByteFormat::LittleEndian)
    body.write_bytes(0_u32, IO::ByteFormat::LittleEndian)
    body.write_byte(0x20_u8)
    body.write_byte(0_u8)
    body.write_byte(name.bytesize.to_u8)
    body.write(name.to_slice)
    body.write_bytes(LHA.crc16(contents), IO::ByteFormat::LittleEndian)
    header = body.to_slice.dup
    archive = IO::Memory.new
    archive.write_byte(header.size.to_u8)
    archive.write_byte((header.sum(0) & 0xFF).to_u8)
    archive.write(header)
    archive.write(packed)
    archive.write_byte(0_u8)
    bytes = archive.to_slice.dup
    if damaged
      bytes[0] = 'x'.ord.to_u8
      bytes[1] = 'x'.ord.to_u8
      bytes[7] = 'x'.ord.to_u8
      bytes[8] = 'x'.ord.to_u8
      bytes[9] = 0_u8
      bytes[10] = 0_u8
    end
    bytes
  end

  # A VTX file. *frames* is one array of 14 register values per frame.
  def self.vtx(frames : Array(Array(Int32)), id : String = "ay", mode : Int32 = 1, loop_frame : Int32 = 0,
               clock : Int32 = 1_773_400, rate : Int32 = 50, year : Int32 = 1999,
               strings : Array(String) = ["Title", "Author", "Program", "Editor", "Comment"],
               old : Bool = false, packed : Bytes? = nil, size : Int32? = nil) : Bytes
    registers = IO::Memory.new
    14.times { |reg| frames.each { |frame| registers.write_byte(frame[reg].to_u8) } }
    io = IO::Memory.new
    io.write(id.to_slice)
    io.write_byte(mode.to_u8)
    io.write_bytes(loop_frame.to_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(clock.to_u32, IO::ByteFormat::LittleEndian)
    io.write_byte(rate.to_u8)
    io.write_bytes(year.to_u16, IO::ByteFormat::LittleEndian) unless old
    io.write_bytes((size || registers.size).to_u32, IO::ByteFormat::LittleEndian)
    strings.each do |text|
      io.write(text.to_slice)
      io.write_byte(0_u8)
    end
    io.write(packed || lh5(registers.to_slice))
    io.to_slice.dup
  end

  # The unpacked data of a YM3! (or, with *loop_frame*, YM3b) file.
  def self.ym3(frames : Array(Array(Int32)), loop_frame : Int32? = nil) : Bytes
    io = IO::Memory.new
    io.write((loop_frame ? "YM3b" : "YM3!").to_slice)
    14.times { |reg| frames.each { |frame| io.write_byte(frame[reg].to_u8) } }
    io.write_bytes(loop_frame.to_u32, IO::ByteFormat::LittleEndian) if loop_frame
    io.to_slice.dup
  end

  # The unpacked data of a YM5! or YM6! file. *frames* holds 16 values per frame.
  def self.ym5(frames : Array(Array(Int32)), id : String = "YM6!", interleaved : Bool = true, clock : Int32 = 2_000_000,
               rate : Int32 = 50, loop_frame : Int32 = 0, drums : Array(Bytes) = [] of Bytes,
               extra : Bytes = Bytes.empty, strings : Array(String) = ["Song", "Author", "Comment"],
               attributes : Int32? = nil, end_marker : String = "End!", cut : Int32 = 0) : Bytes
    io = IO::Memory.new
    io.write(id.to_slice)
    io.write("LeOnArD!".to_slice)
    io.write_bytes(frames.size.to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes((attributes || (interleaved ? 1 : 0)).to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(drums.size.to_u16, IO::ByteFormat::BigEndian)
    io.write_bytes(clock.to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(rate.to_u16, IO::ByteFormat::BigEndian)
    io.write_bytes(loop_frame.to_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(extra.size.to_u16, IO::ByteFormat::BigEndian)
    io.write(extra)
    drums.each do |sample|
      io.write_bytes(sample.size.to_u32, IO::ByteFormat::BigEndian)
      io.write(sample)
    end
    strings.each do |text|
      io.write(text.to_slice)
      io.write_byte(0_u8)
    end
    data = IO::Memory.new
    if interleaved
      16.times { |reg| frames.each { |frame| data.write_byte(frame[reg].to_u8) } }
    else
      frames.each { |frame| 16.times { |reg| data.write_byte(frame[reg].to_u8) } }
    end
    io.write(data.to_slice[0, data.size - cut])
    io.write(end_marker.to_slice)
    io.to_slice.dup
  end

  # A VGM file of 256 header bytes, an optional extra header, the *commands*
  # and an optional GD3 tag. *loop_at* is the offset of the loop point inside
  # *commands*. *second_clock* adds an extra header that gives the clock of the
  # second AY8910 (and, as noise, one entry for another chip).
  def self.vgm(commands : Bytes, version : UInt32 = 0x171_u32, ay_clock : UInt32 = 1_789_772_u32,
               chip_type : UInt8 = 0_u8, flags : UInt8 = 1_u8, rate : UInt32 = 0_u32, loop_at : Int32? = nil,
               gd3 : Array(String)? = nil, second_clock : UInt32? = nil) : Bytes
    extra = IO::Memory.new
    if second_clock
      extra.write_bytes(12_u32, IO::ByteFormat::LittleEndian) # size of the extra header
      extra.write_bytes(8_u32, IO::ByteFormat::LittleEndian)  # clock list, relative to this field
      extra.write_bytes(0_u32, IO::ByteFormat::LittleEndian)  # no volume list
      extra.write_byte(2_u8)                                  # two entries
      extra.write_byte(0x02_u8)                               # another chip ...
      extra.write_bytes(3_579_545_u32, IO::ByteFormat::LittleEndian)
      extra.write_byte(AY_ID)
      extra.write_bytes(second_clock, IO::ByteFormat::LittleEndian)
    end
    data_at = 0x100 + extra.size
    header = Bytes.new(0x100)
    put = ->(offset : Int32, value : UInt32) do
      4.times { |i| header[offset + i] = ((value >> (8 * i)) & 0xFF).to_u8 }
    end
    header[0, 4].copy_from("Vgm ".to_slice)
    put.call(0x08, version)
    put.call(0x34, (data_at - 0x34).to_u32)
    put.call(0x74, ay_clock)
    header[0x78] = chip_type
    header[0x79] = flags
    put.call(0x24, rate)
    put.call(0x1C, (data_at + loop_at - 0x1C).to_u32) if loop_at
    put.call(0xBC, (0x100 - 0xBC).to_u32) if second_clock
    tag = gd3 ? gd3_tag(gd3) : Bytes.empty
    put.call(0x14, (data_at + commands.size - 0x14).to_u32) if gd3
    io = IO::Memory.new
    io.write(header)
    io.write(extra.to_slice)
    io.write(commands)
    io.write(tag)
    io.to_slice.dup
  end

  AY_ID = 0x12_u8

  # A GD3 tag with the given strings, each in UTF-16LE and ended by two zeros.
  def self.gd3_tag(strings : Array(String)) : Bytes
    body = IO::Memory.new
    strings.each do |text|
      text.each_char { |char| body.write_bytes(char.ord.to_u16, IO::ByteFormat::LittleEndian) }
      body.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
    end
    io = IO::Memory.new
    io.write("Gd3 ".to_slice)
    io.write(Bytes[0, 1, 0, 0])
    io.write_bytes(body.size.to_u32, IO::ByteFormat::LittleEndian)
    io.write(body.to_slice)
    io.to_slice.dup
  end

  def self.gzip(data : Bytes) : Bytes
    io = IO::Memory.new
    Compress::Gzip::Writer.open(io, &.write(data))
    io.to_slice.dup
  end

  # One song of an AY file. *declared_lengths* replaces the length written in a block's record, and
  # *outside* marks blocks whose offset leads outside the file.
  record AYSong, name : String = "", length : Int32 = 0, fade : Int32 = 0, high : Int32 = 0, low : Int32 = 0,
    stack : Int32 = 0xFFFF, init : Int32 = 0, interrupt : Int32 = 0,
    blocks : Array({Int32, Bytes}) = [] of {Int32, Bytes}, declared_lengths : Array(Int32?) = [] of Int32?,
    outside : Array(Bool) = [] of Bool

  # An AY file (type EMUL by default): the 20 byte header, the texts, the song
  # structures, and for each song its data, points, block records and block
  # data. Pointers are signed 16-bit and count from their own position.
  def self.ay(songs : Array(AYSong), author : String = "", misc : String = "", file_version : Int32 = 0,
              player_version : Int32 = 3, first_song : Int32 = 0, type : String = "EMUL") : Bytes
    out = IO::Memory.new
    patches = Array({Int32, Int32}).new # {position of a pointer field, target}
    pad = -> { out.write_byte(0_u8) if out.pos.odd? }
    out.write("ZXAY".to_slice)
    out.write(type.to_slice)
    out.write_byte(file_version.to_u8)
    out.write_byte(player_version.to_u8)
    out.write_bytes(0_u16, IO::ByteFormat::BigEndian) # no special player
    strings = Hash(String, Int32).new
    text = ->(value : String) do
      strings[value] ||= begin
        position = out.pos
        out.write(value.to_slice)
        out.write_byte(0_u8)
        position
      end
    end
    field_author = out.pos
    out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
    field_misc = out.pos
    out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
    out.write_byte((songs.size - 1).to_u8)
    out.write_byte(first_song.to_u8)
    field_songs = out.pos
    out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
    author_at = text.call(author)
    misc_at = text.call(misc)
    pad.call
    songs_at = out.pos
    structure_fields = songs.map do
      fields = {out.pos, out.pos + 2}
      out.write_bytes(0_u32, IO::ByteFormat::BigEndian)
      fields
    end
    songs.each_with_index do |song, index|
      name_at = text.call(song.name)
      pad.call
      data_at = out.pos
      Bytes[0, 1, 2, 3].each { |channel| out.write_byte(channel) }
      out.write_bytes(song.length.to_u16, IO::ByteFormat::BigEndian)
      out.write_bytes(song.fade.to_u16, IO::ByteFormat::BigEndian)
      out.write_byte(song.high.to_u8)
      out.write_byte(song.low.to_u8)
      points_field = out.pos
      out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
      blocks_field = out.pos
      out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
      points_at = out.pos
      out.write_bytes(song.stack.to_u16, IO::ByteFormat::BigEndian)
      out.write_bytes(song.init.to_u16, IO::ByteFormat::BigEndian)
      out.write_bytes(song.interrupt.to_u16, IO::ByteFormat::BigEndian)
      blocks_at = out.pos
      record_fields = song.blocks.map do |address, bytes|
        out.write_bytes(address.to_u16, IO::ByteFormat::BigEndian)
        out.write_bytes(bytes.size.to_u16, IO::ByteFormat::BigEndian)
        field = out.pos
        out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
        field
      end
      out.write_bytes(0_u16, IO::ByteFormat::BigEndian)
      song.blocks.each_with_index do |(_, bytes), block|
        pad.call
        if song.outside[block]?
          # The offset of this block leads far outside the file.
          position = out.pos
          out.pos = record_fields[block]
          out.write_bytes(0x7FFF_u16, IO::ByteFormat::BigEndian)
          out.pos = position
        else
          patches << {record_fields[block], out.pos}
        end
        out.write(bytes)
        if declared = song.declared_lengths[block]?
          position = out.pos
          out.pos = record_fields[block] - 2
          out.write_bytes(declared.to_u16, IO::ByteFormat::BigEndian)
          out.pos = position
        end
      end
      patches << {structure_fields[index][0], name_at}
      patches << {structure_fields[index][1], data_at}
      patches << {points_field, points_at}
      patches << {blocks_field, blocks_at}
    end
    patches << {field_author, author_at}
    patches << {field_misc, misc_at}
    patches << {field_songs, songs_at}
    bytes = out.to_slice.dup
    patches.each do |field, target|
      offset = (target - field).to_i16!
      bytes[field] = (offset >> 8).to_u8!
      bytes[field + 1] = (offset & 0xFF).to_u8!
    end
    bytes
  end

  # Z80 code that writes *value* to AY register *reg* through the ZX ports.
  def self.zx_ay_write(reg : Int32, value : Int32) : Array(UInt8)
    [0x01, 0xFD, 0xFF, 0x3E, reg, 0xED, 0x79, 0x06, 0xBF, 0x3E, value, 0xED, 0x79].map(&.to_u8)
  end

  # Z80 code that writes *value* to AY register *reg* through the CPC ports.
  def self.cpc_ay_write(reg : Int32, value : Int32) : Array(UInt8)
    [0x01, 0x00, 0xF4, 0x3E, reg, 0xED, 0x79,               # latch = register
     0x01, 0x00, 0xF6, 0x3E, 0xC0, 0xED, 0x79,              # control: select
     0x01, 0x00, 0xF4, 0x3E, value, 0xED, 0x79,             # latch = value
     0x01, 0x00, 0xF6, 0x3E, 0x80, 0xED, 0x79].map(&.to_u8) # control: write
  end

  # Z80 code that writes the register A to AY register *reg* (ZX ports); it changes B, C and D.
  def self.zx_ay_write_a(reg : Int32) : Array(UInt8)
    [0x57, 0x01, 0xFD, 0xFF, 0x3E, reg, 0xED, 0x79, 0x06, 0xBF, 0xED, 0x51].map(&.to_u8)
  end
end
