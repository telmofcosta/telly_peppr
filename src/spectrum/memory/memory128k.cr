# ZX Spectrum 128K memory map with bank switching.
#
# The 128K extends the 48K with 128 KB of RAM organized as eight 16 KB pages
# and two switchable 16 KB ROM banks. The 64 KB address space is divided into
# four 16 KB slots:
#
#   Slot 0 (0x0000-0x3FFF) - ROM, switchable between ROM 0 (128K editor) and
#                            ROM 1 (48K BASIC). Writes are silently ignored.
#   Slot 1 (0x4000-0x7FFF) - RAM page 5 (always). Contended by ULA.
#                            Contains the normal display file and attributes.
#   Slot 2 (0x8000-0xBFFF) - RAM page 2 (always). Uncontended.
#   Slot 3 (0xC000-0xFFFF) - RAM page 0-7 (switchable via port 0x7FFD).
#                            Contended when an odd-numbered page is selected.
#
# Paging is controlled by port 0x7FFD (active when A15=0 and A1=0):
#   Bits 0-2: RAM page number for slot 3
#   Bit 3:    Screen select (0 = page 5, 1 = page 7)
#   Bit 4:    ROM select (0 = ROM 0, 1 = ROM 1)
#   Bit 5:    Paging lock - once set, all further writes to 0x7FFD are
#             ignored until hardware reset.
#
# Contention: a per-page mask (`@contended_pages`) says which pages share
# the bus with the ULA. Standard 128K/+2 marks pages 1, 3, 5, 7 (odd pages).
# +2A/+3 would mark pages 4, 5, 6, 7 - set a different mask at construction.
# Slot 1 is always page 5, so it follows `@contended_pages[5]`. Slot 3 is
# contended only when the currently-mapped page's mask bit is set. The
# contention timing and delay pattern are identical to the 48K.
class Spectrum::Memory::Memory128K < Z80::MemoryBus
  include Spectrum::Memory::RamMapped

  # Size of each ROM/RAM page in bytes (16 KB).
  PAGE_SIZE = 0x4000_u16

  # Start of contended memory region (slot 1).
  CONTENDED_START = 0x4000_u16

  # End of contended memory region for slot 1 (exclusive).
  CONTENDED_END = 0x8000_u16

  # Start of slot 3 (switchable RAM page).
  SLOT3_START = 0xC000_u16

  # Two 16 KB ROM banks: ROM 0 (128K editor), ROM 1 (48K BASIC).
  @roms : StaticArray(Bytes, 2)

  # Eight 16 KB RAM pages (pages 0-7).
  @pages : StaticArray(Bytes, 8)

  # Raw paging register value (port 0x7FFD).
  @port_7ffd : UInt8 = 0_u8

  # Once set, paging writes are ignored until reset.
  @paging_locked : Bool = false

  # CPU reference for contention timing. Same circular dependency pattern
  # as the 48K Memory class - set via `cpu=` after both are created.
  @cpu : Z80::CPU? = nil

  # ULA reference for mid-instruction rendering catch-up.
  @ula : Spectrum::ULA::ULA48K? = nil

  # Per-page contention mask. Index = page number (0-7), value = whether that page shares the bus
  # with the ULA. Standard 128K/+2 uses the odd-page mask; +2A/+3 would use {F,F,F,F,T,T,T,T}.
  # Source of truth for contention decisions - `@slot3_contended` and slot 1 contention are derived
  # from this.
  CONTENDED_PAGES_128K = StaticArray[
    false, true, false, true, false, true, false, true,
  ]

  @contended_pages : StaticArray(Bool, 8)

  # Cached per-slot state, recomputed by apply_paging() on every paging write. The hot path
  # (read/write/contend) consults these fields so it never branches on the raw port register. Slots
  # 1 and 2 are fixed on 128K (always page 5 and page 2 respectively); on +3 hardware they become
  # per-slot variable when special all-RAM mode is active. The `is_screen` / `is_rom` / `contended`
  # flags exist so the hot path can treat all four slots uniformly.
  @slot0 : Bytes              # Bytes mapped at 0x0000-0x3FFF (ROM or RAM)
  @slot0_is_rom : Bool = true # When true, writes to slot 0 are ignored
  @slot1_page : Bytes         # Bytes mapped at 0x4000-0x7FFF
  @slot1_is_screen : Bool     # Whether slot 1 currently maps page 5 or 7
  @slot1_contended : Bool     # Whether slot 1 page is contended
  @slot2_page : Bytes         # Bytes mapped at 0x8000-0xBFFF
  @slot2_contended : Bool     # Whether slot 2 page is contended
  @slot3_page : Bytes         # Bytes mapped at 0xC000-0xFFFF
  @slot3_is_screen : Bool     # Whether slot 3 currently maps page 5 or 7
  @slot3_contended : Bool     # Whether slot 3 page is contended

  # Loads a 128K memory map from two ROM files on disk.
  # ROM 0 is the 128K editor/menu, ROM 1 is the 48K BASIC interpreter.
  #
  # Raises `ArgumentError` if either file is not exactly 16,384 bytes.
  def self.from_roms(rom0_path : String, rom1_path : String) : self
    new(File.read(rom0_path).to_slice, File.read(rom1_path).to_slice)
  end

  # Creates a new 128K memory map with the given ROM data.
  # ROM bytes are copied, so the caller's buffers are not aliased.
  # RAM is initialized to zero. Initial state: ROM 0, page 0 in slot 3,
  # normal screen (page 5), paging unlocked.
  #
  # *contended_pages* selects which RAM pages share the bus with the ULA.
  # Defaults to the standard 128K/+2 odd-page mask.
  #
  # Raises `ArgumentError` if either ROM is not exactly 16,384 bytes.
  def initialize(rom0 : Bytes, rom1 : Bytes,
                 @contended_pages : StaticArray(Bool, 8) = CONTENDED_PAGES_128K)
    if rom0.size != PAGE_SIZE
      raise ArgumentError.new("ROM 0 must be exactly #{PAGE_SIZE} bytes, got #{rom0.size}")
    end
    if rom1.size != PAGE_SIZE
      raise ArgumentError.new("ROM 1 must be exactly #{PAGE_SIZE} bytes, got #{rom1.size}")
    end

    @roms = StaticArray[rom0.dup, rom1.dup]
    @pages = StaticArray(Bytes, 8).new { Bytes.new(PAGE_SIZE, 0_u8) }

    # Initial state on 128K: ROM 0 in slot 0, page 5 in slot 1, page 2 in slot 2, page 0 in slot 3,
    # normal screen, paging unlocked. Slot 1 always maps page 5 on 128K (hence is_screen=true,
    # contended=true); slot 2 always maps page 2 (uncontended, never the screen). +3 hardware
    # overrides this in apply_paging when special mode is active.
    @slot0 = @roms[0]
    @slot1_page = @pages[5]
    @slot1_is_screen = true
    @slot1_contended = @contended_pages[5]
    @slot2_page = @pages[2]
    @slot2_contended = @contended_pages[2]
    @slot3_page = @pages[0]
    @slot3_is_screen = false
    @slot3_contended = @contended_pages[0]
  end

  # Connects the CPU for contention timing. Must be called after both
  # Memory128K and CPU are created.
  def cpu=(@cpu : Z80::CPU)
  end

  # Connects the ULA for rendering catch-up on memory writes.
  def ula=(@ula : Spectrum::ULA::ULA48K)
  end

  # Reads a byte from the given 16-bit address. Dispatches to the appropriate slot. Contention is
  # applied by the CPU tick handlers (at T1 of each M-cycle), not here - applying it here too would
  # double-count, adding ~3 T-states per contended access on average and breaking long delay loops
  # in custom loaders (POk in particular).
  def read(address : UInt16) : UInt8
    @on_read.try &.call(address)
    if address < PAGE_SIZE
      @slot0.unsafe_fetch(address)
    elsif address < CONTENDED_END
      @slot1_page.unsafe_fetch(address &- PAGE_SIZE)
    elsif address < SLOT3_START
      @slot2_page.unsafe_fetch(address &- CONTENDED_END)
    else
      @slot3_page.unsafe_fetch(address &- SLOT3_START)
    end
  end

  # Reads a byte without firing the debugger read hook.
  def peek(address : UInt16) : UInt8
    if address < PAGE_SIZE
      @slot0.unsafe_fetch(address)
    elsif address < CONTENDED_END
      @slot1_page.unsafe_fetch(address &- PAGE_SIZE)
    elsif address < SLOT3_START
      @slot2_page.unsafe_fetch(address &- CONTENDED_END)
    else
      @slot3_page.unsafe_fetch(address &- SLOT3_START)
    end
  end

  def basic_rom : Bytes
    @roms[1]
  end

  def basic_rom_active? : Bool
    trap_rom_active?
  end

  # Where `address` falls in the 8 RAM pages laid end to end (`ram_pages`):
  # page * 16384 + offset in page, for the page currently mapped there. -1 for
  # ROM.
  def ram_offset(address : UInt16) : Int32
    return -1 if address < PAGE_SIZE && @slot0_is_rom
    mapped = if address < PAGE_SIZE
               @slot0
             elsif address < CONTENDED_END
               @slot1_page
             elsif address < SLOT3_START
               @slot2_page
             else
               @slot3_page
             end
    page = @pages.index { |candidate| candidate.to_unsafe == mapped.to_unsafe }
    page ? page * PAGE_SIZE + (address & 0x3FFF) : -1
  end

  # Writes a byte to the given 16-bit address. ROM writes (slot 0) are silently ignored. Contention
  # is applied by the CPU tick handlers, not here (see `read` for rationale).
  def write(address : UInt16, value : UInt8) : Nil
    @on_write.try &.call(address, value)
    if address < PAGE_SIZE
      return if @slot0_is_rom
      @slot0[address] = value
    elsif address < CONTENDED_END
      # Display/attributes (page 5 or 7) occupy the first 0x1B00 bytes.
      if @slot1_is_screen && address < (PAGE_SIZE &+ 0x1B00_u16)
        ula_render_catchup(2)
      end
      @slot1_page[address &- PAGE_SIZE] = value
    elsif address < SLOT3_START
      @slot2_page[address &- CONTENDED_END] = value
    else
      if @slot3_is_screen && (address &- SLOT3_START) < 0x1B00_u16
        ula_render_catchup(2)
      end
      @slot3_page[address &- SLOT3_START] = value
    end
  end

  # See Memory48K#write for why we pass cpu.tstates + 2 (matches real Z80
  # byte-commit timing at end of MW T3).
  @[AlwaysInline]
  private def ula_render_catchup(offset : Int32) : Nil
    if ula = @ula
      if cpu = @cpu
        ula.render_up_to_tstates(cpu.tstates + offset)
      end
    end
  end

  # Applies ULA contention delay using the 128K contention table. Slots 1 and 3 are contended when
  # their per-slot `contended` flag is set; on 128K slot 1 is always contended (page 5) and slot 3
  # follows the currently-mapped page. Subclasses override delay_for() to use a different contention
  # table (e.g. +3 hardware shifts the start by one T-state).
  @[AlwaysInline]
  def contend(address : UInt16) : Nil
    contended = case
                when address < PAGE_SIZE     then false
                when address < CONTENDED_END then @slot1_contended
                when address < SLOT3_START   then @slot2_contended
                else                              @slot3_contended
                end
    if contended
      if cpu = @cpu
        delay = delay_for(cpu.tstates)
        cpu.tstates += delay if delay > 0
      end
    end
  end

  # Applies I/O contention for a port access using 128K timing. Same four-pattern model as the 48K.
  # The "contended high byte" check mirrors `contend` - i.e. it consults the per-slot contended
  # flags so subclasses with non-128K contention masks behave correctly.
  def io_contend(port : UInt16) : Nil
    cpu = @cpu
    return unless cpu

    contended_high = case
                     when port < PAGE_SIZE     then false
                     when port < CONTENDED_END then @slot1_contended
                     when port < SLOT3_START   then @slot2_contended
                     else                           @slot3_contended
                     end
    ula_port = (port & 0x0001) == 0

    if contended_high
      if ula_port
        # C:1, C:3
        d1 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d2 - 1
      else
        # C:1, C:1, C:1, C:1
        d1 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d1 + 1
        d2 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d2 + 1
        d3 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d3 + 1
        d4 = delay_for(cpu.tstates).to_i64
        cpu.tstates += d4 - 3
      end
    elsif ula_port
      # N:1, C:3
      cpu.tstates += 1
      d = delay_for(cpu.tstates).to_i64
      cpu.tstates += d - 1
    end
    # N:4 - no contention at all, nothing to add.
  end

  # Per-T-state contention delay. 128K hardware uses Contention.delay_128k;
  # subclasses (e.g. MemoryPlus3) override to point at a different table.
  @[AlwaysInline]
  protected def delay_for(tstates : Int64) : UInt8
    Spectrum::Memory::Contention.delay_128k(tstates)
  end

  # Writes the paging register (port 0x7FFD). Called by ULA128K when the CPU writes to this port. If
  # paging is locked (bit 5 was previously set), the write is silently ignored.
  def write_port_7ffd(value : UInt8) : Nil
    return if @paging_locked
    @port_7ffd = value
    apply_paging
  end

  # Returns which RAM page the ULA should read for display rendering.
  # 0 = page 5 (normal screen), 1 = page 7 (shadow screen).
  @[AlwaysInline]
  def screen_page : UInt8
    (@port_7ffd & 0x08) != 0 ? 7_u8 : 5_u8
  end

  # Returns the current paging register value (for snapshot saving/loading).
  def port_7ffd : UInt8
    @port_7ffd
  end

  # The 128K (and +2, hardware-identical) maps the 48K BASIC ROM to ROM 1. Bit 4 of $7FFD selects: 0
  # = 128K editor (ROM 0), 1 = 48K BASIC (ROM 1). The tape trap only matches when ROM 1 is paged so
  # it doesn't intercept unrelated code in the editor ROM that happens to live at $0556.
  def trap_rom_active? : Bool
    (@port_7ffd & 0x10) != 0
  end

  # Live RAM as an array of the 8 page slices, for the rewind ring to diff
  # and patch directly. The slices alias the actual RAM, so writing them
  # writes memory; paging caches are unaffected (they reference the same
  # slices). ROM is excluded - it never changes.
  def ram_pages : Array(Bytes)
    @pages.to_a
  end

  # Direct page read - bypasses address-space mapping. Used by the ULA for
  # shadow screen rendering and by snapshot loaders for page-by-page loading.
  @[AlwaysInline]
  def read_page(page : UInt8, offset : UInt16) : UInt8
    @pages[page].unsafe_fetch(offset)
  end

  # Direct page write - bypasses address-space mapping. Used by snapshot
  # loaders to populate specific RAM pages regardless of current paging state.
  def write_page(page : UInt8, offset : UInt16, value : UInt8) : Nil
    if (page == 5_u8 || page == 7_u8) && offset < 0x1B00_u16
      if ula = @ula
        if cpu = @cpu
          ula.render_up_to_tstates(cpu.tstates + 3)
        end
      end
    end
    @pages[page][offset] = value
  end

  # Resets paging to initial state: ROM 0, page 0 in slot 3, normal screen,
  # paging unlocked. Called on hardware reset.
  def reset_paging : Nil
    @port_7ffd = 0_u8
    @paging_locked = false
    apply_paging
  end

  # Applies cached state from the current paging register value. Called after every write to
  # @port_7ffd. Subclasses (e.g. MemoryPlus3) extend this with their own per-port handling - call
  # `super` first to get the 128K state, then mutate slot fields as needed.
  protected def apply_paging : Nil
    # Bits 0-2: RAM page for slot 3
    page_num = @port_7ffd & 0x07
    @slot3_page = @pages[page_num]
    @slot3_is_screen = page_num == 5_u8 || page_num == 7_u8
    @slot3_contended = @contended_pages[page_num]

    # Bit 4: ROM select (0 = ROM 0, 1 = ROM 1). On +3 hardware the
    # subclass overrides this to also factor in port 0x1FFD bit 2.
    @slot0 = @roms[(@port_7ffd >> 4) & 0x01]
    @slot0_is_rom = true

    # Bit 5: paging lock (latches - cannot be cleared except by reset).
    @paging_locked = (@port_7ffd & 0x20) != 0
  end
end
