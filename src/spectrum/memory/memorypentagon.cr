# Pentagon 128 memory map.
#
# Hardware-identical to the 128K from the CPU's perspective: same paging
# register at port 0x7FFD, same eight 16 KB RAM pages, same two switchable
# 16 KB ROM banks. Pentagon differences:
#
#   - No memory or I/O contention (every page is uncontended).
#   - A third 16 KB ROM bank - TR-DOS - paged in/out automatically by an
#     M1 fetch trap (Beta Disk Interface behavior):
#
#       * Page in:  M1 fetch from 0x3D00-0x3DFF while ROM 1 (BASIC 48) is
#                   currently mapped at 0x0000. This is how
#                   `RANDOMIZE USR 15619` (=0x3D03) enters TR-DOS.
#       * Page out: M1 fetch from any address >= 0x4000 (i.e., once
#                   execution leaves the ROM area).
#       * Page in:  an NMI, whichever ROM 0x7FFD selects (as Fuse's
#                   `z80_nmi` calls `beta_page`).
#       * Page-out also happens implicitly when the CPU selects ROM 0
#         (128K editor) via port 0x7FFD - TR-DOS only overlays ROM 1.
#
#   - When TR-DOS ROM is active, port 0xFE-driven tape traps must not
#     fire even though port 0x7FFD's bit 4 still says "ROM 1 selected".
class Spectrum::Memory::MemoryPentagon < Spectrum::Memory::Memory128K
  # Address range that triggers the TR-DOS page-in (whole 0x3D00-0x3DFF page).
  TRDOS_TRAP_PAGE_HI = 0x3D_u16

  # All eight RAM pages uncontended.
  CONTENDED_PAGES_PENTAGON = StaticArray[
    false, false, false, false, false, false, false, false,
  ]

  # Optional TR-DOS ROM (16 KB). Nil if no Beta Disk Interface is fitted -
  # the machine behaves like a Pentagon without the disk add-on.
  @trdos_rom : Bytes?

  # True when TR-DOS ROM is currently mapped at 0x0000-0x3FFF, overlaying
  # the ROM that port 0x7FFD would otherwise select.
  @trdos_active : Bool = false

  def self.from_roms(rom0_path : String, rom1_path : String,
                     trdos_path : String? = nil) : self
    trdos = trdos_path ? File.read(trdos_path).to_slice : nil
    new(File.read(rom0_path).to_slice, File.read(rom1_path).to_slice, trdos)
  end

  def initialize(rom0 : Bytes, rom1 : Bytes, trdos_rom : Bytes? = nil)
    super(rom0, rom1, contended_pages: CONTENDED_PAGES_PENTAGON)
    if trdos_rom
      if trdos_rom.size != PAGE_SIZE
        raise ArgumentError.new("TR-DOS ROM must be exactly #{PAGE_SIZE} bytes, got #{trdos_rom.size}")
      end
      @trdos_rom = trdos_rom.dup
    end
  end

  # Pentagon has no memory contention.
  @[AlwaysInline]
  def contend(address : UInt16) : Nil
  end

  # Pentagon has no I/O contention.
  def io_contend(port : UInt16) : Nil
  end

  # True when TR-DOS ROM is currently mapped at 0x0000-0x3FFF.
  def trdos_active? : Bool
    @trdos_active
  end

  # Restores the TR-DOS overlay flag from a snapshot. Setting it to true is a
  # no-op if no TR-DOS ROM is loaded - the overlay can't be made active
  # without a ROM to map. On the next M1 fetch at >= 0x4000 the page-out
  # logic in on_m1_fetch will deactivate the overlay normally.
  def restore_trdos_state(active : Bool) : Nil
    if active && (rom = @trdos_rom)
      @trdos_active = true
      @slot0 = rom
    else
      @trdos_active = false
      @slot0 = @roms[(@port_7ffd >> 4) & 0x01]
    end
  end

  # Tape trap must not fire while TR-DOS ROM is overlaid, even though port
  # 0x7FFD bit 4 still indicates ROM 1. The trap address 0x0556 lives in
  # BASIC ROM; TR-DOS ROM has unrelated code there.
  def trap_rom_active? : Bool
    return false if @trdos_active
    super
  end

  # M1-fetch trap. Called by the CPU at T2 of every opcode fetch - must
  # stay cheap. Two cases:
  #
  #   * Page in: a fetch in 0x3D00-0x3DFF while ROM 1 (BASIC) is currently
  #     mapped. We never page in over ROM 0 - real Beta hardware only
  #     overlays ROM 1.
  #   * Page out: a fetch at >= 0x4000. Cheap path is "address high byte
  #     != 0x3D and TR-DOS not active" - one branch and out.
  def on_m1_fetch(address : UInt16) : Nil
    if @trdos_active
      # The exit condition is "fetch leaves the ROM area" - i.e. address
      # is anywhere in RAM (>= 0x4000). Fetches within ROM keep TR-DOS in.
      if address >= PAGE_SIZE
        @trdos_active = false
        # Restore whichever ROM port 0x7FFD currently selects.
        @slot0 = @roms[(@port_7ffd >> 4) & 0x01]
      end
    else
      rom_trdos = @trdos_rom
      return if rom_trdos.nil?
      # Page-in only when ROM 1 (BASIC 48) is currently mapped - bit 4 of
      # 0x7FFD set - and the fetch lands inside 0x3D00-0x3DFF.
      if (@port_7ffd & 0x10) != 0 && (address >> 8) == TRDOS_TRAP_PAGE_HI
        @trdos_active = true
        @slot0 = rom_trdos
      end
    end
  end

  # An NMI pages TR-DOS in, as Fuse's `z80_nmi` does with `beta_page`, so the CPU runs TR-DOS's NMI
  # handler at 0x0066. Fuse does this whichever ROM port 0x7FFD selects, and so does this method.
  # Unknown: what a real Pentagon maps at 0x0000 for an NMI taken while ROM 0 is selected.
  def on_nmi : Nil
    if rom = @trdos_rom
      @trdos_active = true
      @slot0 = rom
    end
  end

  # Port 0x7FFD writes can deselect ROM 1, which also implicitly pages TR-DOS out (Beta overlays ROM
  # 1 only). Call super first to get the normal slot0 update, then enforce the TR-DOS overlay if
  # it's still legitimate.
  protected def apply_paging : Nil
    super
    if @trdos_active
      if (@port_7ffd & 0x10) != 0 && (rom = @trdos_rom)
        # ROM 1 still selected - keep TR-DOS overlaid.
        @slot0 = rom
      else
        # ROM 0 selected (or TR-DOS ROM absent) - drop the overlay.
        @trdos_active = false
      end
    end
  end
end
