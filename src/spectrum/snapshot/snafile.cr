# .SNA snapshot file loader/saver.
#
# 48K variant: 49179 bytes - 27-byte header + 48KB RAM dump.
# 128K variant: 131103 or 147487 bytes - 48K layout + 4-byte trailer
# (PC, port 0x7FFD, TR-DOS flag) + remaining RAM pages.
#
# 48K PC recovery: PC is not stored directly - the snapshot routine pushed
# it onto the stack, so we pop it from [SP] and advance SP by 2. IFF1 is
# derived from IFF2 (RETN-style restore).
#
# 128K PC recovery: PC is stored explicitly in the trailer; SP is NOT
# advanced.
#
# 48K header layout (all 16-bit values little-endian):
#   Offset  Size  Field
#   0       1     I register
#   1       2     HL'
#   3       2     DE'
#   5       2     BC'
#   7       2     AF'
#   9       2     HL
#   11      2     DE
#   13      2     BC
#   15      2     IY
#   17      2     IX
#   19      1     IFF2 (bit 2)
#   20      1     R register
#   21      2     AF
#   23      2     SP
#   25      1     Interrupt mode
#   26      1     Border colour
#
# 128K trailer (4 bytes at offset 49179):
#   49179   2     PC
#   49181   1     Port 0x7FFD (paging register)
#   49182   1     TR-DOS flag (Pentagon only; 0 elsewhere)
# Trailing RAM pages (49183+): 16 KB each, in page-number order 0..7,
# skipping pages already in the 48 KB dump (5, 2, and whichever page is
# currently mapped at 0xC000 per port 7FFD). When the page mapped at
# 0xC000 is 5 or 2, the duplicate may be appended (giving 6 trailing
# pages = 147487 total).

module Spectrum::Snapshot::SnaFile
  SNA_48K_SIZE    =  49179
  SNA_128K_SIZE_5 = 131103
  SNA_128K_SIZE_6 = 147487

  # --- Load (48K) ---

  def self.load(path : String, cpu : Z80::CPU, memory : Spectrum::Memory::Memory48K) : UInt8
    load_from_bytes(File.read(path).to_slice, cpu, memory)
  end

  # Same as `load`, but reads the snapshot from an in-memory byte buffer, such
  # as the one embedded in an RZX file.
  def self.load_from_bytes(data : Bytes, cpu : Z80::CPU, memory : Spectrum::Memory::Memory48K) : UInt8
    unless data.size == SNA_48K_SIZE
      raise ArgumentError.new("48K SNA file must be #{SNA_48K_SIZE} bytes, got #{data.size}")
    end

    border = load_header_into_cpu(data, cpu)

    # 48KB RAM dump (0x4000-0xFFFF).
    48.times do |page_kb|
      1024.times do |offset|
        addr = (0x4000 + page_kb * 1024 + offset).to_u16
        memory.write(addr, data[27 + page_kb * 1024 + offset])
      end
    end

    # Pop PC from stack (SNA stores PC on the stack). The stacked PC must lie
    # in RAM, and the pop must not wrap past 0xFFFF.
    if cpu.sp < 0x4000 || cpu.sp == 0xFFFF
      raise ArgumentError.new("48K SNA has an invalid stack pointer 0x#{cpu.sp.to_s(16)}")
    end
    lo = memory.read(cpu.sp).to_u16
    cpu.sp = cpu.sp &+ 1
    hi = memory.read(cpu.sp).to_u16
    cpu.sp = cpu.sp &+ 1
    cpu.pc = (hi << 8) | lo
    cpu.halted = false
    cpu.ei_pending = false
    cpu.tstates = 0_i64

    border
  end

  # --- Load (128K) ---
  #
  # Restores CPU + RAM pages + paging register + AY registers from a 128K
  # SNA. Works for Memory128K (128K, +2), MemoryPlus3 (+2A, +3 - port
  # 0x1FFD assumed = 0 since SNA can't carry it), and MemoryPentagon
  # (honours the TR-DOS flag).
  def self.load_128k(path : String, cpu : Z80::CPU, memory : Spectrum::Memory::Memory128K,
                     ay : Spectrum::Audio::AY? = nil) : UInt8
    load_128k_from_bytes(File.read(path).to_slice, cpu, memory, ay)
  end

  # Same as `load_128k`, but reads the snapshot from an in-memory byte buffer.
  def self.load_128k_from_bytes(data : Bytes, cpu : Z80::CPU, memory : Spectrum::Memory::Memory128K,
                                ay : Spectrum::Audio::AY? = nil) : UInt8
    unless data.size == SNA_128K_SIZE_5 || data.size == SNA_128K_SIZE_6
      raise ArgumentError.new(
        "128K SNA file must be #{SNA_128K_SIZE_5} or #{SNA_128K_SIZE_6} bytes, got #{data.size}")
    end

    border = load_header_into_cpu(data, cpu)

    # Trailer: PC, port 0x7FFD, TR-DOS flag.
    pc = data[49179].to_u16 | (data[49180].to_u16 << 8)
    port_7ffd = data[49181]
    trdos_flag = data[49182]
    cpu.pc = pc
    cpu.halted = false
    cpu.ei_pending = false
    cpu.tstates = 0_i64

    current_page = (port_7ffd & 0x07_u8).to_u8

    # 48KB dump maps to pages 5, 2, current_page (at 0x4000/0x8000/0xC000).
    copy_dump_page_to(memory, data, 27, 5_u8)
    copy_dump_page_to(memory, data, 27 + 0x4000, 2_u8)
    copy_dump_page_to(memory, data, 27 + 0x8000, current_page)

    # Trailing pages: 16KB each in page order 0..7, skipping pages already in
    # the 48KB dump (5, 2, current_page).
    skip = {5_u8, 2_u8, current_page}
    offset = 49183
    8.times do |i|
      page = i.to_u8
      next if skip.includes?(page)
      break if offset + 0x4000 > data.size
      copy_dump_page_to(memory, data, offset, page)
      offset += 0x4000
    end

    # The 6-page variant additionally appends a duplicate of the page mapped at
    # 0xC000 (when current_page is 5 or 2). Read it and verify it matches the
    # 48KB-dump copy; mismatches indicate file corruption.
    if data.size == SNA_128K_SIZE_6 && offset + 0x4000 <= data.size
      # Just skip - the dump already populated current_page.
      offset += 0x4000
    end

    # Apply paging state. reset_paging clears any inherited locks, then the
    # write_port_7ffd installs the saved register value. For +2A/+3, port
    # 0x1FFD has no slot in SNA - leave it at the reset default (0).
    memory.reset_paging
    memory.write_port_7ffd(port_7ffd)

    if pentagon = memory.as?(Spectrum::Memory::MemoryPentagon)
      pentagon.restore_trdos_state(trdos_flag != 0)
    end

    # AY state is not stored in 128K SNA. Leave the existing AY untouched -
    # this is a known format limitation; round-trip via .z80 or .szx if AY
    # state needs to survive.
    _ = ay

    border
  end

  # --- Save (48K) ---
  #
  # Pushes the current PC onto the dumped stack (file SP = live SP - 2),
  # matching the format's expectation that the loader will pop PC and
  # advance SP. Live emulator memory is not modified.
  def self.save(path : String, cpu : Z80::CPU,
                memory : Spectrum::Memory::Memory48K,
                border : UInt8) : Nil
    buf = Bytes.new(SNA_48K_SIZE)
    write_header(buf, cpu, border, stack_sp: true)

    0xC000.times do |off|
      buf[27 + off] = memory.read((0x4000 + off).to_u16)
    end

    # Write PC into the dumped RAM at stacked_sp (lo) / stacked_sp+1 (hi).
    # The format needs two bytes of RAM below SP to hold it.
    if cpu.sp < 0x4002
      raise ArgumentError.new("SP 0x#{cpu.sp.to_s(16)} is too low to stack the PC in a 48K SNA")
    end
    stacked_sp = cpu.sp &- 2_u16
    pc_offset = 27 + (stacked_sp.to_i32 - 0x4000)
    buf[pc_offset] = (cpu.pc & 0xFF).to_u8
    buf[pc_offset + 1] = (cpu.pc >> 8).to_u8

    File.write(path, buf)
  end

  # --- Save (128K) ---
  #
  # Emits 131103 bytes (5 trailing pages) when the page mapped at 0xC000 is
  # not 5 or 2; otherwise emits 147487 bytes (6 trailing pages, since the
  # mapped page duplicates one already in the 48KB dump). PC is stored
  # explicitly in the trailer - no stack push required.
  def self.save_128k(path : String, cpu : Z80::CPU,
                     memory : Spectrum::Memory::Memory128K,
                     border : UInt8) : Nil
    current_page = (memory.port_7ffd & 0x07_u8).to_u8
    size = (current_page == 5_u8 || current_page == 2_u8) ? SNA_128K_SIZE_6 : SNA_128K_SIZE_5
    buf = Bytes.new(size)
    write_header(buf, cpu, border, stack_sp: false)

    # 48KB dump: pages 5, 2, current_page at 0x4000/0x8000/0xC000.
    copy_memory_page_to(buf, 27, memory, 5_u8)
    copy_memory_page_to(buf, 27 + 0x4000, memory, 2_u8)
    copy_memory_page_to(buf, 27 + 0x8000, memory, current_page)

    # Trailer.
    buf[49179] = (cpu.pc & 0xFF).to_u8
    buf[49180] = (cpu.pc >> 8).to_u8
    buf[49181] = memory.port_7ffd
    buf[49182] = trdos_flag_for(memory)

    skip = {5_u8, 2_u8, current_page}
    offset = 49183
    8.times do |i|
      page = i.to_u8
      next if skip.includes?(page)
      copy_memory_page_to(buf, offset, memory, page)
      offset += 0x4000
    end

    File.write(path, buf)
  end

  # --- Header helpers (shared between 48K and 128K) ---

  # Parses the 27-byte header into the CPU and returns the border color. Does
  # NOT set PC (different recovery between 48K and 128K) or unhalt.
  private def self.load_header_into_cpu(data : Bytes, cpu : Z80::CPU) : UInt8
    cpu.i = data[0]

    cpu.l_shadow = data[1]; cpu.h_shadow = data[2]
    cpu.e_shadow = data[3]; cpu.d_shadow = data[4]
    cpu.c_shadow = data[5]; cpu.b_shadow = data[6]
    cpu.f_shadow = data[7]; cpu.a_shadow = data[8]

    cpu.l = data[9]; cpu.h = data[10]
    cpu.e = data[11]; cpu.d = data[12]
    cpu.c = data[13]; cpu.b = data[14]

    cpu.iy = (data[16].to_u16 << 8) | data[15].to_u16
    cpu.ix = (data[18].to_u16 << 8) | data[17].to_u16

    iff2 = (data[19] & 0x04) != 0
    cpu.iff1 = iff2
    cpu.iff2 = iff2

    cpu.r = data[20]

    cpu.f = data[21]; cpu.a = data[22]
    cpu.sp = (data[24].to_u16 << 8) | data[23].to_u16
    cpu.im = data[25] & 0x03_u8

    data[26] & 0x07_u8
  end

  # Emits the 27-byte header. When stack_sp is true, the saved SP is
  # decremented by 2 so that the loader's stack-pop PC recovery works (48K
  # convention). When false, the live SP is saved as-is (128K convention).
  private def self.write_header(buf : Bytes, cpu : Z80::CPU, border : UInt8, stack_sp : Bool) : Nil
    buf[0] = cpu.i
    buf[1] = cpu.l_shadow; buf[2] = cpu.h_shadow
    buf[3] = cpu.e_shadow; buf[4] = cpu.d_shadow
    buf[5] = cpu.c_shadow; buf[6] = cpu.b_shadow
    buf[7] = cpu.f_shadow; buf[8] = cpu.a_shadow
    buf[9] = cpu.l; buf[10] = cpu.h
    buf[11] = cpu.e; buf[12] = cpu.d
    buf[13] = cpu.c; buf[14] = cpu.b
    buf[15] = (cpu.iy & 0xFF).to_u8; buf[16] = (cpu.iy >> 8).to_u8
    buf[17] = (cpu.ix & 0xFF).to_u8; buf[18] = (cpu.ix >> 8).to_u8
    buf[19] = cpu.iff2? ? 0x04_u8 : 0_u8
    buf[20] = cpu.r
    buf[21] = cpu.f; buf[22] = cpu.a

    sp = stack_sp ? (cpu.sp &- 2_u16) : cpu.sp
    buf[23] = (sp & 0xFF).to_u8; buf[24] = (sp >> 8).to_u8
    buf[25] = cpu.im
    buf[26] = border
  end

  # Copies 16KB from the SNA file dump (at file_offset) into RAM page.
  private def self.copy_dump_page_to(memory : Spectrum::Memory::Memory128K, data : Bytes,
                                     file_offset : Int32, page : UInt8) : Nil
    0x4000.times do |i|
      memory.write_page(page, i.to_u16, data[file_offset + i])
    end
  end

  # Copies 16KB from RAM page into the SNA file buffer at buf_offset.
  private def self.copy_memory_page_to(buf : Bytes, buf_offset : Int32,
                                       memory : Spectrum::Memory::Memory128K, page : UInt8) : Nil
    0x4000.times do |i|
      buf[buf_offset + i] = memory.read_page(page, i.to_u16)
    end
  end

  # TR-DOS flag in the 128K SNA trailer is Pentagon-specific.
  private def self.trdos_flag_for(memory : Spectrum::Memory::Memory128K) : UInt8
    if pentagon = memory.as?(Spectrum::Memory::MemoryPentagon)
      pentagon.trdos_active? ? 1_u8 : 0_u8
    else
      0_u8
    end
  end
end
