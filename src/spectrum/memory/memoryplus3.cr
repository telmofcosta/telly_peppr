# ZX Spectrum +3 architecture memory map (used by +2A and +3).
#
# Extends Memory128K with the +3-class paging additions:
#
#   - Four ROMs instead of two. The active ROM is selected by combining
#     bit 4 of port 0x7FFD (low bit) with bit 2 of port 0x1FFD (high bit):
#       7FFD bit 4 = 0, 1FFD bit 2 = 0 → ROM 0 (+3 editor)
#       7FFD bit 4 = 1, 1FFD bit 2 = 0 → ROM 1 (+3 syntax checker)
#       7FFD bit 4 = 0, 1FFD bit 2 = 1 → ROM 2 (+3 DOS)
#       7FFD bit 4 = 1, 1FFD bit 2 = 1 → ROM 3 (48K BASIC)
#
#   - Port 0x1FFD (decoded as `(port & 0xF002) == 0x1000`) controls a
#     "special all-RAM" paging mode. When 0x1FFD bit 0 = 1, all four
#     16KB slots are filled with RAM pages (slot 0 stops being ROM); the
#     specific page set is selected by bits 1-2:
#       Mode 0: pages 0,1,2,3   Mode 1: pages 4,5,6,7
#       Mode 2: pages 4,5,6,3   Mode 3: pages 4,7,6,3
#
#   - Contention: pages 4-7 are contended (vs the 128K's 1,3,5,7) and
#     the first contended T-state is 14362 instead of 14361 (one tick
#     later in the frame).
#
#   - Paging lock: when 0x7FFD bit 5 latches the lock, BOTH 0x7FFD and
#     0x1FFD are frozen until reset.
#
# Bit 3 of 0x1FFD is the floppy motor signal: exposed via `motor_on?`
# so ULAPlus3 can forward it to the FDC. Bit 4 (Centronics strobe) is
# still out of scope here - no Centronics emulation in this build. Writes to
# those bits are stored but produce no side effects in this class.
class Spectrum::Memory::MemoryPlus3 < Spectrum::Memory::Memory128K
  # +3 hardware contends pages 4-7 (the upper half of the 8 RAM banks) rather than the 128K's
  # odd-page mask. Used by both apply_paging and the slot-1/slot-2 indirection set up in initialize.
  CONTENDED_PAGES_PLUS3 = StaticArray[
    false, false, false, false, true, true, true, true,
  ]

  # Page sets selected by 0x1FFD bits 1-2 when bit 0 = 1 (special all-RAM mode). Indexed by mode,
  # then slot (0..3). Source: ZX Spectrum +3 technical reference.
  SPECIAL_PAGE_MAP = StaticArray[
    StaticArray[0_u8, 1_u8, 2_u8, 3_u8],
    StaticArray[4_u8, 5_u8, 6_u8, 7_u8],
    StaticArray[4_u8, 5_u8, 6_u8, 3_u8],
    StaticArray[4_u8, 7_u8, 6_u8, 3_u8],
  ]

  # Two extra ROMs (ROM 2 and ROM 3) on top of the inherited ROM 0/1.
  # Stored separately because Memory128K's @roms is a fixed StaticArray(Bytes, 2).
  @rom2 : Bytes
  @rom3 : Bytes

  # Raw value of port 0x1FFD. Updated by write_port_1ffd.
  @port_1ffd : UInt8 = 0_u8

  # Loads a +3-class memory map from four ROM files on disk.
  # The ROMs are identical between +2A and +3 hardware.
  #
  # Raises `ArgumentError` if any file is not exactly 16,384 bytes.
  def self.from_roms(rom0_path : String, rom1_path : String,
                     rom2_path : String, rom3_path : String) : self
    new(File.read(rom0_path).to_slice,
      File.read(rom1_path).to_slice,
      File.read(rom2_path).to_slice,
      File.read(rom3_path).to_slice)
  end

  def initialize(rom0 : Bytes, rom1 : Bytes, rom2 : Bytes, rom3 : Bytes)
    super(rom0, rom1, contended_pages: CONTENDED_PAGES_PLUS3)
    if rom2.size != PAGE_SIZE
      raise ArgumentError.new("ROM 2 must be exactly #{PAGE_SIZE} bytes, got #{rom2.size}")
    end
    if rom3.size != PAGE_SIZE
      raise ArgumentError.new("ROM 3 must be exactly #{PAGE_SIZE} bytes, got #{rom3.size}")
    end
    @rom2 = rom2.dup
    @rom3 = rom3.dup
    # Slot 1 is contended on +3 (page 5 is in the +3 mask), but we set it
    # explicitly for symmetry with the parent's initialize.
    @slot1_contended = CONTENDED_PAGES_PLUS3[5]
    @slot2_contended = CONTENDED_PAGES_PLUS3[2]
  end

  # Writes the +3 paging register. Like 0x7FFD, ignored when paging is locked. Only the bits that
  # affect memory mapping (0..2) trigger a full apply_paging - but we apply unconditionally because
  # the cost is negligible compared to gating per-bit.
  def write_port_1ffd(value : UInt8) : Nil
    return if @paging_locked
    @port_1ffd = value
    apply_paging
  end

  # Returns the current 0x1FFD register value (for snapshot save/load).
  def port_1ffd : UInt8
    @port_1ffd
  end

  # +2A / +3 keep the 48K BASIC ROM in slot ROM 3, selected by combining bit 4 of $7FFD (low) with
  # bit 2 of $1FFD (high). Special all-RAM mode (bit 0 of $1FFD) takes ROM out of slot 0 entirely,
  # in which case the trap must stay dormant - $0556 then addresses RAM, not the loader.
  def trap_rom_active? : Bool
    return false if (@port_1ffd & 0x01) != 0
    rom_index = ((@port_7ffd >> 4) & 0x01) | ((@port_1ffd >> 1) & 0x02)
    rom_index == 3
  end

  # Bit 3 of 0x1FFD drives the floppy motor signal. Forwarded to the FDC by ULAPlus3 after each
  # 0x1FFD write - kept here so all 1FFD bit interpretation lives next to the register itself.
  def motor_on? : Bool
    (@port_1ffd & 0x08) != 0
  end

  # Resets paging to power-on state - clears both 0x7FFD and 0x1FFD.
  def reset_paging : Nil
    @port_1ffd = 0_u8
    super
  end

  # Override: +3 uses its own contention table (one T-state shifted from
  # the 128K table).
  @[AlwaysInline]
  protected def delay_for(tstates : Int64) : UInt8
    Spectrum::Memory::Contention.delay_plus3(tstates)
  end

  # Override: extend the 128K paging logic with the +3 specifics.
  # Strategy: call super (which sets up slot 0 from 0x7FFD and slot 3
  # from the page bits), then overwrite slot 0 / slot 1 / slot 2 if
  # we're in special all-RAM mode, and finally fix up slot 0's ROM
  # selection to use the combined 7FFD/1FFD bits.
  protected def apply_paging : Nil
    super
    if (@port_1ffd & 0x01) != 0
      apply_special_paging
    else
      apply_normal_paging
    end
  end

  # Normal paging mode (0x1FFD bit 0 = 0): slot 0 = ROM, slot 1 = page 5,
  # slot 2 = page 2 (the standard 128K layout). Slot 3 was set up by
  # super() from 0x7FFD bits 0-2. We reset slots 1 and 2 explicitly here
  # so a special→normal transition restores the default mapping (super
  # doesn't touch them, so they'd otherwise keep the special-mode pages).
  private def apply_normal_paging : Nil
    rom_index = ((@port_7ffd >> 4) & 0x01) | ((@port_1ffd >> 1) & 0x02)
    @slot0 = case rom_index
             when 0 then @roms[0]
             when 1 then @roms[1]
             when 2 then @rom2
             else        @rom3
             end
    @slot0_is_rom = true

    @slot1_page = @pages[5]
    @slot1_is_screen = true
    @slot1_contended = @contended_pages[5]
    @slot2_page = @pages[2]
    @slot2_contended = @contended_pages[2]
  end

  # Special all-RAM paging mode (0x1FFD bit 0 = 1): all four slots are filled with RAM pages from
  # the SPECIAL_PAGE_MAP entry selected by 0x1FFD bits 1-2. Slot 3 in special mode follows this map,
  # *not* 0x7FFD bits 0-2 - so we overwrite super's slot 3 setup as well.
  private def apply_special_paging : Nil
    mode = (@port_1ffd >> 1) & 0x03
    pages = SPECIAL_PAGE_MAP[mode]

    page0 = pages[0]
    @slot0 = @pages[page0]
    @slot0_is_rom = false

    page1 = pages[1]
    @slot1_page = @pages[page1]
    @slot1_is_screen = page1 == 5_u8 || page1 == 7_u8
    @slot1_contended = @contended_pages[page1]

    page2 = pages[2]
    @slot2_page = @pages[page2]
    @slot2_contended = @contended_pages[page2]

    page3 = pages[3]
    @slot3_page = @pages[page3]
    @slot3_is_screen = page3 == 5_u8 || page3 == 7_u8
    @slot3_contended = @contended_pages[page3]
  end
end
