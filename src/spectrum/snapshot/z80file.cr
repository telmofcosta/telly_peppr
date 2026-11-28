# Loader for .z80 snapshot files (v1, v2, v3).
#
# The .z80 format stores a complete Spectrum machine state: all CPU registers,
# interrupt mode, border color, and a compressed memory dump. This loader
# supports both 48K and 128K snapshots.
#
# Format overview:
#   - v1: 30-byte header + compressed/raw 48KB memory dump. Detected when
#     PC at offset 6-7 is non-zero. Always 48K.
#   - v2/v3: 30-byte header (PC=0) + extended header + paged memory blocks.
#     Extended header length at offset 30-31: 23 = v2, 54/55 = v3.
#     Hardware mode at byte 34 determines 48K vs 128K.
#
# For 128K snapshots, pages are loaded directly via Memory128K#write_page,
# port 0x7FFD is restored from the extended header, and AY registers are
# restored if an AY chip reference is provided.
module Spectrum::Snapshot::Z80File
  # T-states per frame, as the ULA of each machine counts them. A v3 header
  # stores the frame position in quarter frames.
  FRAME_TSTATES_48K      = 69888
  FRAME_TSTATES_128K     = 70908
  FRAME_TSTATES_PENTAGON = 71680

  # Loads a .z80 snapshot into the given CPU and ULA.
  #
  # For 128K snapshots, *memory128k* must be the Memory128K instance so pages
  # can be loaded directly, and *ay* should be the AY chip for register restore.
  # Both are optional - omit them for 48K-only loading.
  #
  # Restores all CPU registers, interrupt state, memory contents, border color,
  # and (for 128K) paging state and AY registers.
  def self.load(path : String, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                memory128k : Spectrum::Memory::Memory128K? = nil,
                ay : Spectrum::Audio::AY? = nil) : Nil
    load_from_bytes(File.read(path).to_slice, cpu, ula,
      memory128k: memory128k, ay: ay)
  end

  # Same as `load`, but reads the snapshot from an in-memory byte buffer.
  # Used by the RZX loader to apply the snapshot embedded in a .rzx file
  # without round-tripping through a temp file.
  def self.load_from_bytes(data : Bytes, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                           memory128k : Spectrum::Memory::Memory128K? = nil,
                           ay : Spectrum::Audio::AY? = nil) : Nil
    raise ArgumentError.new("File too small for .z80 header") if data.size < 30

    # Read the 30-byte common header.
    a = data[0]
    f = data[1]
    bc = read16(data, 2)
    hl = read16(data, 4)
    pc = read16(data, 6)
    sp = read16(data, 8)
    i_reg = data[10]
    r_reg = data[11]

    # Byte 12 holds R bit 7, border color, and the compression flag.
    byte12 = data[12]
    r_reg = (r_reg & 0x7F) | ((byte12 & 0x01) << 7)
    border = (byte12 >> 1) & 0x07
    compressed = (byte12 & 0x20) != 0

    de = read16(data, 13)
    bc_shadow = read16(data, 15)
    de_shadow = read16(data, 17)
    hl_shadow = read16(data, 19)
    a_shadow = data[21]
    f_shadow = data[22]
    iy = read16(data, 23)
    ix = read16(data, 25)
    iff1 = data[27] != 0
    iff2 = data[28] != 0
    im = data[29] & 0x03

    if pc != 0
      # Version 1: 30-byte header + 48KB memory dump (always 48K).
      load_v1_memory(data, 30, cpu.memory, compressed)
    else
      # Version 2 or 3: extended header + paged memory blocks.
      raise ArgumentError.new("File too small for extended header") if data.size < 32
      ext_len = checked_ext_len(data)
      pc = read16(data, 32)
      hw_mode = data[34]

      # Classify the snapshot's hardware mode.
      #
      # v2 hw_mode: 0/1/2 = 48K-class, 3/4 = 128K-class.
      # v3 hw_mode: 0/1/2/3 = 48K-class, 4/5/6/12 = 128K-class
      #   (4=128K, 5=128K+IF1, 6=128K+MGT, 12=+2 - same hardware as 128K),
      #   7/13 = +3-class (+3 / +2A - same physical hardware, different
      #   firmware), 9 = Pentagon. Everything else (Scorpion, TC2048, …)
      #   currently unsupported.
      machine_class = classify_z80_hw_mode(ext_len, hw_mode)
      block_start = 32 + ext_len

      case machine_class
      when :machine_pentagon
        mempent = memory128k.as?(Spectrum::Memory::MemoryPentagon)
        unless mempent
          raise ArgumentError.new(
            "Pentagon snapshot (hw_mode #{hw_mode}) requires --machine pentagon")
        end

        port_7ffd = data[35]
        load_v23_memory_128k(data, block_start, mempent)
        mempent.reset_paging
        mempent.write_port_7ffd(port_7ffd)
        restore_ay_registers(data, ay)
      when :machine_plus3
        memplus3 = memory128k.as?(Spectrum::Memory::MemoryPlus3)
        unless memplus3
          raise ArgumentError.new(
            "+3-class snapshot (hw_mode #{hw_mode}) requires --machine +2A or +3")
        end

        # Restore both paging ports. Byte 35 = 0x7FFD (same offset as
        # 128K). Port 0x1FFD lives at offset 86 only when ext_len = 55
        # (V3X variant) - the +3 extension; with ext_len = 54 there is
        # no 0x1FFD byte and we default it to 0.
        port_7ffd = data[35]
        port_1ffd = ext_len == 55_u16 ? data[86] : 0_u8

        load_v23_memory_128k(data, block_start, memplus3)
        memplus3.reset_paging
        memplus3.write_port_7ffd(port_7ffd)
        memplus3.write_port_1ffd(port_1ffd)
        restore_ay_registers(data, ay)
      when :machine_128k
        raise ArgumentError.new("128K snapshot requires --machine 128k") unless memory128k

        # Restore port 0x7FFD paging state (extended header byte 35).
        port_7ffd = data[35]

        # Load 128K paged memory blocks (pages 3-10 → RAM 0-7).
        load_v23_memory_128k(data, block_start, memory128k)

        # Apply paging state after memory is loaded.
        memory128k.reset_paging
        memory128k.write_port_7ffd(port_7ffd)
        restore_ay_registers(data, ay)
      when :machine_48k
        load_v23_memory_48k(data, block_start, cpu.memory)
      else
        raise ArgumentError.new("Unsupported hardware mode #{hw_mode} in .z80 file")
      end
    end

    # Restore CPU state.
    cpu.a = a
    cpu.f = f
    cpu.bc = bc
    cpu.de = de
    cpu.hl = hl
    cpu.pc = pc
    cpu.sp = sp
    cpu.i = i_reg
    cpu.r = r_reg
    cpu.ix = ix
    cpu.iy = iy
    cpu.iff1 = iff1
    cpu.iff2 = iff2
    cpu.im = im.to_u8
    cpu.a_shadow = a_shadow
    cpu.f_shadow = f_shadow
    cpu.b_shadow = (bc_shadow >> 8).to_u8
    cpu.c_shadow = (bc_shadow & 0xFF).to_u8
    cpu.d_shadow = (de_shadow >> 8).to_u8
    cpu.e_shadow = (de_shadow & 0xFF).to_u8
    cpu.h_shadow = (hl_shadow >> 8).to_u8
    cpu.l_shadow = (hl_shadow & 0xFF).to_u8

    reset_run_state(cpu, frame_position(data, ula.frame_tstates))

    # Restore border color.
    ula.write(0xFE_u16, border)
  end

  # The extended header length, which must be 23, 54 or 55 and fit in the file.
  private def self.checked_ext_len(data : Bytes) : UInt16
    ext_len = read16(data, 30)
    unless {23_u16, 54_u16, 55_u16}.includes?(ext_len)
      raise ArgumentError.new("Unsupported .z80 extended header length #{ext_len}")
    end
    raise ArgumentError.new("File too small for extended header") if data.size < 32 + ext_len
    ext_len
  end

  # The format records neither HALT nor an EI that has just run, so both are
  # cleared; *tstates* is the position inside the frame.
  private def self.reset_run_state(cpu : Z80::CPU, tstates : Int64) : Nil
    cpu.halted = false
    cpu.ei_pending = false
    cpu.tstates = tstates
  end

  # The T-state counter inside the current frame, from bytes 55-57 of a v3
  # header: the low and high bytes count the T-states left in the current
  # quarter frame (minus one) and byte 57 numbers the quarter, counting from
  # the third. Older headers carry no counter.
  private def self.frame_position(data : Bytes, frame_tstates : Int32) : Int64
    return 0_i64 if read16(data, 6) != 0 || read16(data, 30) < 54 || data.size < 58

    quarter = (frame_tstates // 4).to_i64
    remaining = data[55].to_i64 | (data[56].to_i64 << 8)
    quarter_number = ((data[57].to_i64 + 1) % 4) + 1
    position = quarter_number * quarter - (remaining + 1)
    position >= quarter * 4 ? 0_i64 : position
  end

  # Dispatches to the appropriate saver based on the machine model string.
  # Accepts the full machine state - unused arguments are tolerated so callers
  # can pass everything they have.
  def self.save(path : String, cpu : Z80::CPU, border : UInt8, model : String,
                memory48k : Spectrum::Memory::Memory48K? = nil,
                memory128k : Spectrum::Memory::Memory128K? = nil,
                ay : Spectrum::Audio::AY? = nil) : Nil
    case model
    when "48k"
      mem = memory48k || raise ArgumentError.new("Z80 save 48k requires Memory48K")
      save_48k(path, cpu, mem, border)
    when "128k", "+2"
      mem = memory128k || raise ArgumentError.new("Z80 save 128k/+2 requires Memory128K")
      ay_chip = ay || raise ArgumentError.new("Z80 save 128k/+2 requires AY")
      save_128k(path, cpu, mem, ay_chip, border, hw_mode: HW_BY_MODEL[model])
    when "+2A", "+3"
      mem = memory128k.as?(Spectrum::Memory::MemoryPlus3) ||
            raise ArgumentError.new("Z80 save +2A/+3 requires MemoryPlus3")
      ay_chip = ay || raise ArgumentError.new("Z80 save +2A/+3 requires AY")
      save_plus3(path, cpu, mem, ay_chip, border, hw_mode: HW_BY_MODEL[model])
    when "pentagon"
      mem = memory128k || raise ArgumentError.new("Z80 save pentagon requires Memory128K")
      ay_chip = ay || raise ArgumentError.new("Z80 save pentagon requires AY")
      save_pentagon(path, cpu, mem, ay_chip, border)
    else
      raise ArgumentError.new("Z80 save: unknown model #{model.inspect}")
    end
  end

  # Hardware ids written to byte 34 of a v3 header.
  HW_48K      =  0_u8
  HW_128K     =  4_u8
  HW_PLUS3    =  7_u8
  HW_PENTAGON =  9_u8
  HW_PLUS2    = 12_u8
  HW_PLUS2A   = 13_u8

  HW_BY_MODEL = {"128k" => HW_128K, "+2" => HW_PLUS2, "+2A" => HW_PLUS2A, "+3" => HW_PLUS3}

  # 48K Z80 v3: hw_mode 0, no paging, no AY, 3 RAM pages.
  def self.save_48k(path : String, cpu : Z80::CPU,
                    memory : Spectrum::Memory::Memory48K,
                    border : UInt8) : Nil
    buf = IO::Memory.new
    write_common_header(buf, cpu, border)
    write_v3_ext_header(buf, cpu, hw_mode: HW_48K, port_7ffd: 0_u8,
      ay: nil, port_1ffd: nil, frame_tstates: FRAME_TSTATES_48K)

    [{4_u8, 0x8000_u16}, {5_u8, 0xC000_u16}, {8_u8, 0x4000_u16}].each do |(page, base)|
      write16(buf, 0xFFFF_u16)
      buf.write_byte(page)
      0x4000.times do |off|
        buf.write_byte(memory.read((base &+ off.to_u16).to_u16))
      end
    end

    File.write(path, buf.to_slice)
  end

  # 128K Z80 v3: hw_mode 4 (12 for the +2), 8 RAM pages, AY.
  def self.save_128k(path : String, cpu : Z80::CPU,
                     memory : Spectrum::Memory::Memory128K,
                     ay : Spectrum::Audio::AY,
                     border : UInt8, hw_mode : UInt8 = HW_128K) : Nil
    save_128k_class(path, cpu, memory, ay, border, hw_mode: hw_mode, port_1ffd: nil,
      frame_tstates: FRAME_TSTATES_128K)
  end

  # +2A / +3 Z80 v3X: hw_mode 13 for the +2A and 7 for the +3, ext_len 55,
  # port 1FFD carried at byte 86.
  def self.save_plus3(path : String, cpu : Z80::CPU,
                      memory : Spectrum::Memory::MemoryPlus3,
                      ay : Spectrum::Audio::AY,
                      border : UInt8, hw_mode : UInt8 = HW_PLUS3) : Nil
    save_128k_class(path, cpu, memory, ay, border,
      hw_mode: hw_mode, port_1ffd: memory.port_1ffd, frame_tstates: FRAME_TSTATES_128K)
  end

  # Pentagon 128 Z80 v3: hw_mode 9, no contention, otherwise 128K-shaped.
  def self.save_pentagon(path : String, cpu : Z80::CPU,
                         memory : Spectrum::Memory::Memory128K,
                         ay : Spectrum::Audio::AY,
                         border : UInt8) : Nil
    save_128k_class(path, cpu, memory, ay, border, hw_mode: HW_PENTAGON, port_1ffd: nil,
      frame_tstates: FRAME_TSTATES_PENTAGON)
  end

  # Shared 128K-class writer used by save_128k, save_plus3, and save_pentagon.
  # When port_1ffd is non-nil, emits the V3X (ext_len=55) variant with byte
  # 86 = port_1ffd; otherwise the standard V3 (ext_len=54).
  private def self.save_128k_class(path : String, cpu : Z80::CPU,
                                   memory : Spectrum::Memory::Memory128K,
                                   ay : Spectrum::Audio::AY,
                                   border : UInt8,
                                   hw_mode : UInt8,
                                   port_1ffd : UInt8?,
                                   frame_tstates : Int32) : Nil
    buf = IO::Memory.new
    write_common_header(buf, cpu, border)
    write_v3_ext_header(buf, cpu, hw_mode: hw_mode, port_7ffd: memory.port_7ffd,
      ay: ay, port_1ffd: port_1ffd, frame_tstates: frame_tstates)

    # 8 RAM pages × 16 KB, uncompressed. .z80 page numbering: 3=RAM0..10=RAM7.
    8.times do |ram_page|
      write16(buf, 0xFFFF_u16)
      buf.write_byte((ram_page + 3).to_u8)
      0x4000.times do |off|
        buf.write_byte(memory.read_page(ram_page.to_u8, off.to_u16))
      end
    end

    File.write(path, buf.to_slice)
  end

  # 30-byte common header. PC = 0 marks v2/v3 (the real PC is in the ext header).
  private def self.write_common_header(buf : IO, cpu : Z80::CPU, border : UInt8) : Nil
    buf.write_byte(cpu.a)
    buf.write_byte(cpu.f)
    write16(buf, cpu.bc)
    write16(buf, cpu.hl)
    write16(buf, 0_u16) # PC = 0 -> v2/v3
    write16(buf, cpu.sp)
    buf.write_byte(cpu.i)
    buf.write_byte(cpu.r & 0x7F)
    # byte 12: R bit 7 | border << 1
    buf.write_byte(((cpu.r >> 7) & 0x01) | ((border & 0x07) << 1))
    write16(buf, cpu.de)
    write16(buf, ((cpu.b_shadow.to_u16) << 8) | cpu.c_shadow.to_u16)
    write16(buf, ((cpu.d_shadow.to_u16) << 8) | cpu.e_shadow.to_u16)
    write16(buf, ((cpu.h_shadow.to_u16) << 8) | cpu.l_shadow.to_u16)
    buf.write_byte(cpu.a_shadow)
    buf.write_byte(cpu.f_shadow)
    write16(buf, cpu.iy)
    write16(buf, cpu.ix)
    buf.write_byte(cpu.iff1? ? 0xFF_u8 : 0_u8)
    buf.write_byte(cpu.iff2? ? 0xFF_u8 : 0_u8)
    buf.write_byte(cpu.im & 0x03_u8)
  end

  # v3 extended header. Layout (after the 2-byte ext_len prefix):
  #   32-33: PC
  #   34   : hw_mode
  #   35   : port 0x7FFD
  #   36   : byte 36 (IF1 / emulation flags, 0 here)
  #   37   : modify-hardware and AY flags (0: the AY of a 128K-class machine
  #          needs no flag, and the 16K / +2 / +2A variants have their own ids)
  #   38   : AY-selected register
  #   39-54: 16 AY register values
  #   55-56: T-states left in the current quarter frame, minus one
  #   57   : quarter frame number, counting from the third
  #   58-85: Spectator, MGT and Multiface bytes (0 here)
  #   86   : V3X only - port 0x1FFD (+2A/+3 second paging port)
  private def self.write_v3_ext_header(buf : IO, cpu : Z80::CPU,
                                       hw_mode : UInt8, port_7ffd : UInt8,
                                       ay : Spectrum::Audio::AY?, port_1ffd : UInt8?,
                                       frame_tstates : Int32) : Nil
    ext_len = port_1ffd ? 55_u16 : 54_u16
    write16(buf, ext_len)
    write16(buf, cpu.pc)
    buf.write_byte(hw_mode)
    buf.write_byte(port_7ffd)
    buf.write_byte(0_u8) # byte 36
    buf.write_byte(0_u8) # byte 37
    buf.write_byte(ay ? ay.selected_register : 0_u8)
    16.times do |reg_r|
      buf.write_byte(ay ? ay.register_value(reg_r) : 0_u8)
    end
    quarter = (frame_tstates // 4).to_i64
    position = cpu.tstates % frame_tstates
    write16(buf, (quarter - (position % quarter) - 1).to_u16)
    buf.write_byte((((position // quarter) + 3) % 4).to_u8)
    (86 - 58).times { buf.write_byte(0_u8) } # bytes 58-85
    buf.write_byte(port_1ffd) if port_1ffd
  end

  # Reads a little-endian 16-bit value from data at the given offset.
  private def self.read16(data : Bytes, offset : Int32) : UInt16
    data[offset].to_u16 | (data[offset + 1].to_u16 << 8)
  end

  # Writes a little-endian 16-bit value.
  private def self.write16(io : IO, value : UInt16) : Nil
    io.write_byte((value & 0xFF).to_u8)
    io.write_byte((value >> 8).to_u8)
  end

  # True when the memory dump uses ED-ED compression (byte 12 bit 5).
  def self.compressed?(data : Bytes) : Bool
    data.size > 12 && (data[12] & 0x20) != 0
  end

  # Maps a (ext_len, hw_mode) pair to a machine class symbol. Returns :unsupported for snapshots
  # from machines this loader doesn't model (Scorpion, TC2048/2068, etc.).
  def self.classify_z80_hw_mode(ext_len : UInt16, hw_mode : UInt8) : Symbol
    if ext_len == 23 # v2
      case hw_mode
      when 0, 1, 2 then :machine_48k
      when 3, 4    then :machine_128k
      else              classify_extension_hw_mode(hw_mode)
      end
    else # v3+
      case hw_mode
      when 0, 1, 2, 3  then :machine_48k
      when 4, 5, 6, 12 then :machine_128k
      else                  classify_extension_hw_mode(hw_mode)
      end
    end
  end

  # Hardware ids from 7 up, which both v2 and v3 headers may carry. Id 8 is
  # the +3 as written by XZX.
  private def self.classify_extension_hw_mode(hw_mode : UInt8) : Symbol
    case hw_mode
    when 7, 8, 13 then :machine_plus3
    when 9        then :machine_pentagon
    when 12       then :machine_128k
    else               :unsupported
    end
  end

  # Restores AY-3-8912 register state from extended header bytes 39-54.
  # No-op when the AY chip isn't provided or the file is too short to
  # contain the AY block (some early v2 writers truncated the header).
  private def self.restore_ay_registers(data : Bytes, ay : Spectrum::Audio::AY?) : Nil
    return unless ay_chip = ay
    return if data.size <= 38 + 16
    16.times do |reg_r|
      ay_chip.select_register(reg_r.to_u8)
      ay_chip.write_register(0_i64, data[39 + reg_r])
    end
    ay_chip.select_register(data[38])
  end

  # Loads v1 memory: a single 48KB block (compressed or raw) starting at
  # offset, written to addresses 0x4000-0xFFFF.
  private def self.load_v1_memory(data : Bytes, offset : Int32, memory : Z80::MemoryBus, compressed : Bool) : Nil
    if compressed
      decompress(data, offset, data.size, 0xC000).each_with_index do |byte, i|
        memory.write((0x4000 + i).to_u16, byte)
      end
    else
      # Raw 48KB dump (0x4000-0xFFFF = 0xC000 bytes).
      0xC000.times do |i|
        break if offset + i >= data.size
        memory.write((0x4000 + i).to_u16, data[offset + i])
      end
    end
  end

  # Loads v2/v3 paged memory blocks for 48K snapshots.
  #
  # Each block has a 3-byte header: 2 bytes compressed length + 1 byte page number.
  # For 48K: page 4 → 0x8000, page 5 → 0xC000, page 8 → 0x4000.
  # Length 0xFFFF means 16384 bytes of uncompressed data.
  private def self.load_v23_memory_48k(data : Bytes, offset : Int32, memory : Z80::MemoryBus) : Nil
    pos = offset

    while pos + 3 <= data.size
      block_len = read16(data, pos)
      page = data[pos + 2]
      pos += 3

      # Map page number to base address (48K layout).
      base = case page
             when 4 then 0x8000_u16 # 8000-BFFF
             when 5 then 0xC000_u16 # C000-FFFF
             when 8 then 0x4000_u16 # 4000-7FFF
             else
               # Skip unknown pages (ROM pages, Multiface, etc.).
               skip = block_len == 0xFFFF ? 0x4000 : block_len.to_i32
               pos += skip
               next
             end

      page_bytes(data, pos, block_len).each_with_index do |byte, i|
        memory.write(base &+ i.to_u16, byte)
      end
      pos += block_len == 0xFFFF_u16 ? 0x4000 : block_len.to_i32
    end
  end

  # Loads v2/v3 paged memory blocks for 128K snapshots.
  #
  # For 128K: pages 3-10 map to RAM pages 0-7. Pages 0 and 11 are ROM pages
  # (skipped - the emulator uses its own ROM images). Each page is written
  # directly via Memory128K#write_page, bypassing the address-space mapping.
  private def self.load_v23_memory_128k(data : Bytes, offset : Int32, memory : Spectrum::Memory::Memory128K) : Nil
    pos = offset

    while pos + 3 <= data.size
      block_len = read16(data, pos)
      page = data[pos + 2]
      pos += 3

      # Map .z80 page number to 128K RAM page index (0-7).
      # .z80 pages: 3=RAM0, 4=RAM1, 5=RAM2, 6=RAM3, 7=RAM4, 8=RAM5, 9=RAM6, 10=RAM7
      ram_page = page.to_i32 - 3
      if ram_page < 0 || ram_page > 7
        # Skip ROM pages (0, 11) and unknown pages.
        skip = block_len == 0xFFFF ? 0x4000 : block_len.to_i32
        pos += skip
        next
      end

      page_bytes(data, pos, block_len).each_with_index do |byte, i|
        memory.write_page(ram_page.to_u8, i.to_u16, byte)
      end
      pos += block_len == 0xFFFF_u16 ? 0x4000 : block_len.to_i32
    end
  end

  # The decoded bytes of a v2/v3 memory page (up to 16KB): the raw slice when
  # *block_len* is 0xFFFF, otherwise the ED-ED-decompressed block of
  # *block_len* input bytes. Shorter than 16KB only on a truncated file.
  private def self.page_bytes(data : Bytes, pos : Int32, block_len : UInt16) : Bytes
    return decompress(data, pos, pos + block_len.to_i32, 0x4000) unless block_len == 0xFFFF_u16

    n = {0x4000, data.size - pos}.min
    n > 0 ? data[pos, n] : Bytes.empty
  end

  # Decodes the .z80 ED-ED run-length scheme from data[pos...limit], returning
  # the bytes actually produced (at most *out_size*). Stops at the output cap
  # or the input limit, so the caller controls how much memory it overwrites
  # (a partial v1 dump leaves the rest of RAM untouched, as the format intends).
  #
  # Encoding: `ED ED count value` emits `value` x count; a lone `ED` followed
  # by a non-ED byte is two literals; a final lone `ED` is a literal; any other
  # byte is a literal. (The v1
  # `00 ED ED 00` end marker needs no special case: a 0-count run emits nothing
  # and, being the last bytes, has no `value` to read, so decoding stops there.)
  #
  # Shared by the v1/v2/v3 loaders and the snapshot preview.
  def self.decompress(data : Bytes, pos : Int32, limit : Int32, out_size : Int32) : Bytes
    limit = data.size if limit > data.size
    buf = Bytes.new(out_size + 1) # 1 byte slack so an ED-pair at the end can't overflow
    o = 0
    p = pos
    while p < limit && o < out_size
      byte = data[p]
      if byte != 0xED
        buf[o] = byte
        o += 1
        p += 1
      elsif p + 1 >= limit
        # A final ED has nothing after it to pair with: it is a literal.
        buf[o] = byte
        o += 1
        p += 1
      elsif data[p + 1] != 0xED
        buf[o] = byte
        buf[o + 1] = data[p + 1]
        o += 2
        p += 2
      elsif p + 4 > limit
        break
      else
        run = data[p + 2].to_i32
        run = out_size - o if o + run > out_size
        value = data[p + 3]
        run.times { |k| buf[o + k] = value }
        o += run
        p += 4
      end
    end
    buf[0, {o, out_size}.min]
  end
end
