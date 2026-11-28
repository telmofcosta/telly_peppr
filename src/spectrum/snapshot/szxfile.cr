# SZX (Spectaculator) save state format - load and save.
#
# The SZX format is chunk-based:
#   - 8-byte file header: "ZXST" magic, version, machine ID, flags
#   - Sequence of chunks, each with 4-byte ID + 4-byte length + data
#
# Supported chunks:
#   Z80R - Z80 CPU registers
#   SPCR - Spectrum ULA/paging state
#   RAMP - RAM page (optionally zlib-compressed)
#   AY\0\0 - AY-3-8912 sound chip registers (128K only)

require "compress/zlib"

module Spectrum::Snapshot::SzxFile
  MAGIC = Bytes[0x5A, 0x58, 0x53, 0x54] # "ZXST"

  MACHINE_48K      = 1_u8
  MACHINE_128K     = 2_u8
  MACHINE_PLUS2    = 3_u8 # +2 (gray) - same hardware as 128K
  MACHINE_PLUS2A   = 4_u8 # +2A (black, +3 architecture without FDC)
  MACHINE_PLUS3    = 5_u8 # +3 (FDC stubbed; same memory/ULA as +2A)
  MACHINE_PENTAGON = 7_u8 # Pentagon 128 (Memory128K-shaped, no contention)

  AY_CHUNK = "AY\0\0"

  Z80R_SIZE = 37
  SPCR_SIZE =  8
  AY_SIZE   = 18

  # Z80R flags that exist from version 1.1, MEMPTR from version 1.4.
  VERSION_1_1 = 0x0101_u16
  VERSION_1_4 = 0x0104_u16

  # --- Load ---

  def self.load(path : String, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                memory48k : Spectrum::Memory::Memory48K? = nil,
                memory128k : Spectrum::Memory::Memory128K? = nil,
                ay : Spectrum::Audio::AY? = nil) : Nil
    load_from_bytes(File.read(path).to_slice, cpu, ula,
      memory48k: memory48k, memory128k: memory128k, ay: ay)
  end

  # Same as `load`, but reads the snapshot from an in-memory byte buffer.
  # Used by the RZX loader to apply the snapshot embedded in a .rzx file
  # without round-tripping through a temp file.
  def self.load_from_bytes(data : Bytes, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                           memory48k : Spectrum::Memory::Memory48K? = nil,
                           memory128k : Spectrum::Memory::Memory128K? = nil,
                           ay : Spectrum::Audio::AY? = nil) : Nil
    raise "SZX file too small" if data.size < 8
    raise "Not an SZX file" unless data[0, 4] == MAGIC

    machine_id = data[6]
    version = (data[4].to_u16 << 8) | data[5]
    check_chunk_framing(data)

    each_chunk(data) do |chunk_id, chunk_data|
      case chunk_id
      when "Z80R"   then load_z80r(chunk_data, cpu, version)
      when "SPCR"   then load_spcr(chunk_data, ula, memory128k)
      when "RAMP"   then load_ramp(chunk_data, memory48k, memory128k, machine_id)
      when AY_CHUNK then load_ay(chunk_data, ay) if ay
      end
    end
  end

  # Raises when a chunk header or a chunk body runs past the end of the data.
  private def self.check_chunk_framing(data : Bytes) : Nil
    pos = 8
    while pos < data.size
      raise "SZX chunk header truncated at offset #{pos}" if pos + 8 > data.size
      len = read32(data, pos + 4)
      if pos.to_u64 + 8 + len > data.size
        raise "SZX chunk #{String.new(data[pos, 4]).inspect} runs past the end of the file"
      end
      pos += 8 + len
    end
  end

  # Yields {chunk_id, chunk_data} for each chunk following the 8-byte file
  # header. Stops cleanly at a truncated or garbage length rather than
  # raising. Does not validate the magic - callers decide how to handle a
  # non-SZX buffer.
  def self.each_chunk(data : Bytes, & : String, Bytes ->) : Nil
    return if data.size < 8
    pos = 8
    while pos + 8 <= data.size
      chunk_id = String.new(data[pos, 4])
      chunk_len = read32(data, pos + 4).to_i32
      break if chunk_len < 0 || pos + 8 + chunk_len > data.size
      yield chunk_id, data[pos + 8, chunk_len]
      pos += 8 + chunk_len
    end
  end

  # Decodes a RAMP chunk payload (2-byte flags, 1-byte page number, then the
  # page data) into {page_num, 16KB page}, zlib-inflating when the compressed
  # flag is set. Returns nil on a too-short payload or wrong inflated size.
  def self.decode_ramp(data : Bytes) : {UInt8, Bytes}?
    return if data.size < 3
    compressed = (read16(data, 0) & 0x01) != 0
    page_num = data[2]
    page_data = data[3, data.size - 3]
    ram = if compressed
            io = IO::Memory.new(page_data)
            Compress::Zlib::Reader.open(io, &.gets_to_end.to_slice)
          else
            page_data
          end
    ram.size == 0x4000 ? {page_num, ram} : nil
  end

  private def self.load_z80r(data : Bytes, cpu : Z80::CPU, version : UInt16) : Nil
    raise "SZX Z80R chunk is #{data.size} bytes, expected #{Z80R_SIZE}" unless data.size == Z80R_SIZE
    cpu.f = data[0]; cpu.a = data[1]
    cpu.bc = read16(data, 2)
    cpu.de = read16(data, 4)
    cpu.hl = read16(data, 6)
    cpu.f_shadow = data[8]; cpu.a_shadow = data[9]
    cpu.b_shadow = (read16(data, 10) >> 8).to_u8
    cpu.c_shadow = (read16(data, 10) & 0xFF).to_u8
    cpu.d_shadow = (read16(data, 12) >> 8).to_u8
    cpu.e_shadow = (read16(data, 12) & 0xFF).to_u8
    cpu.h_shadow = (read16(data, 14) >> 8).to_u8
    cpu.l_shadow = (read16(data, 14) & 0xFF).to_u8
    cpu.ix = read16(data, 16)
    cpu.iy = read16(data, 18)
    cpu.sp = read16(data, 20)
    cpu.pc = read16(data, 22)
    cpu.i = data[24]
    cpu.r = data[25]
    cpu.iff1 = data[26] != 0
    cpu.iff2 = data[27] != 0
    cpu.im = data[28]
    cpu.tstates = read32(data, 29).to_i64
    if version >= VERSION_1_1
      cpu.ei_pending = (data[34] & 0x01) != 0
      cpu.halted = (data[34] & 0x02) != 0
    end
    cpu.wz = read16(data, 35) if version >= VERSION_1_4
  end

  private def self.load_spcr(data : Bytes, ula : Spectrum::ULA::ULA48K,
                             mem128k : Spectrum::Memory::Memory128K?) : Nil
    raise "SZX SPCR chunk is #{data.size} bytes, expected #{SPCR_SIZE}" unless data.size == SPCR_SIZE
    ula.border_color = data[0]
    return unless mem128k

    if data.size > 1
      mem128k.write_port_7ffd(data[1])
    end
    # Byte 2 carries port 0x1FFD on +3-class machines (per the SZX spec). Restoring it through the
    # MemoryPlus3 API keeps cached slot state in sync with the loaded value.
    if data.size > 2 && (memplus3 = mem128k.as?(Spectrum::Memory::MemoryPlus3))
      memplus3.write_port_1ffd(data[2])
    end
  end

  private def self.load_ramp(data : Bytes, mem48k : Spectrum::Memory::Memory48K?,
                             mem128k : Spectrum::Memory::Memory128K?,
                             machine_id : UInt8) : Nil
    decoded = decode_ramp(data)
    return unless decoded
    page_num, ram = decoded

    if mem128k
      # Pages 8 and above belong to machines with more than 128K of RAM.
      return if page_num > 7
      0x4000.times { |i| mem128k.write_page(page_num, i.to_u16, ram[i]) }
    elsif mem48k
      # 48K: page 5 → 0x4000, page 2 → 0x8000, page 0 → 0xC000
      base = case page_num
             when 5 then 0x4000_u16
             when 2 then 0x8000_u16
             when 0 then 0xC000_u16
             else        return
             end
      ram.each_with_index { |byte, i| mem48k.write((base + i).to_u16, byte) }
    end
  end

  private def self.load_ay(data : Bytes, ay : Spectrum::Audio::AY) : Nil
    raise "SZX AY chunk is #{data.size} bytes, expected #{AY_SIZE}" unless data.size == AY_SIZE
    # Load all 16 registers by selecting each and writing
    16.times do |i|
      ay.select_register(i.to_u8)
      ay.write_register(0_i64, data[2 + i])
    end
    # Restore the selected register last
    ay.select_register(data[1])
  end

  # --- Save ---

  def self.save(path : String, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                model : String,
                memory48k : Spectrum::Memory::Memory48K? = nil,
                memory128k : Spectrum::Memory::Memory128K? = nil,
                ay : Spectrum::Audio::AY? = nil) : Nil
    File.write(path, save_to_bytes(cpu, ula, model,
      memory48k: memory48k, memory128k: memory128k, ay: ay))
  end

  # Same as `save`, but returns the serialised file as `Bytes` instead of
  # writing it to disk. Used by the RZX rewind buffer to snapshot emulator
  # state into memory at periodic intervals during playback.
  # `skip_ram` omits the RAMP chunks (leaving CPU / border / paging / AY).
  # The live rewind ring uses this for a cheap per-frame small-state capture
  # (no per-frame zlib of RAM); it carries RAM separately as a delta.
  def self.save_to_bytes(cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                         model : String,
                         memory48k : Spectrum::Memory::Memory48K? = nil,
                         memory128k : Spectrum::Memory::Memory128K? = nil,
                         ay : Spectrum::Audio::AY? = nil,
                         skip_ram : Bool = false) : Bytes
    io = IO::Memory.new

    # File header
    io.write(MAGIC)
    io.write_byte(1_u8) # major version
    io.write_byte(4_u8) # minor version
    io.write_byte(machine_id_for(model))
    io.write_byte(0_u8) # flags

    # Z80R chunk
    write_chunk(io, "Z80R") do |chunk|
      chunk.write_byte(cpu.f); chunk.write_byte(cpu.a)
      write16(chunk, cpu.bc); write16(chunk, cpu.de); write16(chunk, cpu.hl)
      chunk.write_byte(cpu.f_shadow); chunk.write_byte(cpu.a_shadow)
      write16(chunk, (cpu.b_shadow.to_u16 << 8) | cpu.c_shadow.to_u16)
      write16(chunk, (cpu.d_shadow.to_u16 << 8) | cpu.e_shadow.to_u16)
      write16(chunk, (cpu.h_shadow.to_u16 << 8) | cpu.l_shadow.to_u16)
      write16(chunk, cpu.ix); write16(chunk, cpu.iy)
      write16(chunk, cpu.sp); write16(chunk, cpu.pc)
      chunk.write_byte(cpu.i); chunk.write_byte(cpu.r)
      chunk.write_byte(cpu.iff1? ? 1_u8 : 0_u8)
      chunk.write_byte(cpu.iff2? ? 1_u8 : 0_u8)
      chunk.write_byte(cpu.im)
      # SZX Z80R cyclesStart is the T-state offset within the current frame, not an absolute count -
      # so mod by frame length before truncating to u32. (Absolute tstates is Int64 and won't
      # overflow in any realistic run, but a raw .to_u32 silently wraps after ~21 minutes at 3.5
      # MHz.)
      write32(chunk, (cpu.tstates % ula.frame_tstates).to_u32)
      flags = 0_u8
      flags |= 0x01_u8 if cpu.ei_pending?
      flags |= 0x02_u8 if cpu.halted?
      chunk.write_byte(0_u8)  # offset 33: cycles until a held interrupt request ends
      chunk.write_byte(flags) # offset 34
      write16(chunk, cpu.wz)  # offset 35
    end

    # SPCR chunk: border, port 0x7FFD, port 0x1FFD (+3 only), port 0xFE.
    write_chunk(io, "SPCR") do |chunk|
      chunk.write_byte(ula.border_color)
      chunk.write_byte(memory128k ? memory128k.port_7ffd : 0_u8)
      chunk.write_byte(spcr_port_1ffd_byte(memory128k))
      chunk.write_byte(0_u8)          # port 0xFE (not tracked separately)
      chunk.write(Bytes.new(4, 0_u8)) # reserved
    end

    # RAMP chunks
    if skip_ram
      # no RAM pages emitted
    elsif memory128k
      8.times do |page|
        page_data = Bytes.new(0x4000)
        0x4000.times { |i| page_data[i] = memory128k.read_page(page.to_u8, i.to_u16) }
        save_ramp(io, page.to_u8, page_data)
      end
    elsif memory48k
      # 48K: save pages 5, 2, 0
      [{5_u8, 0x4000_u16}, {2_u8, 0x8000_u16}, {0_u8, 0xC000_u16}].each do |page_num, base|
        page = Bytes.new(0x4000)
        page.size.times { |i| page[i] = memory48k.read((base + i).to_u16) }
        save_ramp(io, page_num, page)
      end
    end

    # AY chunk (128K only)
    if ay
      write_chunk(io, AY_CHUNK) do |chunk|
        chunk.write_byte(0_u8) # flags: no Fuller Box, no Melodik
        chunk.write_byte(ay.selected_register)
        16.times { |i| chunk.write_byte(ay.register_value(i)) }
      end
    end

    io.to_slice.dup
  end

  private def self.save_ramp(io : IO, page_num : UInt8, data : Bytes) : Nil
    compressed = IO::Memory.new
    Compress::Zlib::Writer.open(compressed, &.write(data))
    compressed_data = compressed.to_slice

    write_chunk(io, "RAMP") do |chunk|
      write16(chunk, 0x0001_u16) # flags: compressed
      chunk.write_byte(page_num)
      chunk.write(compressed_data)
    end
  end

  # --- Helpers ---

  # Maps a model string to the SZX machine ID byte.
  private def self.machine_id_for(model : String) : UInt8
    case model
    when "128k"     then MACHINE_128K
    when "+2"       then MACHINE_PLUS2
    when "+2A"      then MACHINE_PLUS2A
    when "+3"       then MACHINE_PLUS3
    when "pentagon" then MACHINE_PENTAGON
    else                 MACHINE_48K
    end
  end

  # SPCR byte 2 carries port 0x1FFD on +3-class machines, otherwise it's reserved-zero. Reading it
  # from MemoryPlus3 keeps the saved state round-trippable.
  private def self.spcr_port_1ffd_byte(mem : Spectrum::Memory::Memory128K?) : UInt8
    if memplus3 = mem.as?(Spectrum::Memory::MemoryPlus3)
      memplus3.port_1ffd
    else
      0_u8
    end
  end

  private def self.write_chunk(io : IO, id : String, & : IO ->) : Nil
    chunk = IO::Memory.new
    yield chunk
    io.write(id.to_slice)
    write32(io, chunk.size.to_u32)
    io.write(chunk.to_slice)
  end

  private def self.read16(data : Bytes, offset : Int32) : UInt16
    data[offset].to_u16 | (data[offset + 1].to_u16 << 8)
  end

  private def self.read32(data : Bytes, offset : Int32) : UInt32
    data[offset].to_u32 | (data[offset + 1].to_u32 << 8) |
      (data[offset + 2].to_u32 << 16) | (data[offset + 3].to_u32 << 24)
  end

  private def self.write16(io : IO, value : UInt16) : Nil
    io.write_byte((value & 0xFF).to_u8)
    io.write_byte((value >> 8).to_u8)
  end

  private def self.write32(io : IO, value : UInt32) : Nil
    io.write_byte((value & 0xFF).to_u8)
    io.write_byte(((value >> 8) & 0xFF).to_u8)
    io.write_byte(((value >> 16) & 0xFF).to_u8)
    io.write_byte((value >> 24).to_u8)
  end
end
