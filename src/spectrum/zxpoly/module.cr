# The state of one ZX-Poly module (ZXPOLY.MD sections 1 and 13): its registers R0-R3, its own
# #7FFD, its TR-DOS flag, and the address of its last M1 fetch. The module's CPU and its two buses
# are created by the board, which owns the shared parts.
class Spectrum::ZxPoly::Module
  getter index : Int32

  # R0: bits 2-0 heap base (64 KB steps), 3 write protect, 4 OUT disable, 5-7 one-shot requests.
  property r0 : UInt8
  # R1: HALT notification targets and kinds, local NMI block, CPU0 #7FFD bridge.
  property r1 : UInt8 = 0_u8
  # R2 and R3: low and high byte of the stop address.
  property r2 : UInt8 = 0_u8
  property r3 : UInt8 = 0_u8

  property port_7ffd : UInt8 = 0_u8

  # Set while this CPU runs TR-DOS (section 4, step 2 of an M1).
  property? dos : Bool = false

  # The address of the last M1 fetch, for a read of R0 (section 13).
  property last_m1 : UInt16 = 0_u16

  # The stop latch (sections 4 and 9): set when an M1 matched the stop address. It holds the CPU
  # in /WAIT; a waited CPU does not fetch, so only a local reset ends it.
  property? stop : Bool = false

  # A local reset was requested and has not reached the CPU yet, and the T-state at which the CPU
  # comes out of it.
  property? reset_pending : Bool = false
  property reset_at : Int64 = 0_i64

  # How many of the three local-reset bytes (R1, R2, R3) the CPU is still owed (section 4).
  property owed : Int32 = 0

  # Set while the owed bytes are being returned, from the M1 at address 0 on (`INJ`).
  property? injecting : Bool = false

  # Whether the CPU was halted at its last instruction boundary, to see it enter HALT.
  property? was_halted : Bool = false

  property! cpu : Z80::CPU
  property! memory : Spectrum::ZxPoly::ModuleMemory
  property! io : Spectrum::ZxPoly::ModuleIO

  def initialize(@index : Int32)
    @r0 = (@index * 2).to_u8
  end

  def master? : Bool
    @index == 0
  end

  # System reset (section 2): #7FFD 0, TR-DOS off, R0 = index x 2, R1-R3 0.
  def reset : Nil
    @r0 = (@index * 2).to_u8
    @r1 = @r2 = @r3 = 0_u8
    @port_7ffd = 0_u8
    @dos = false
    @last_m1 = 0_u16
    @stop = false
    @reset_pending = false
    @owed = 0
    @injecting = false
    @was_halted = false
  end

  # `FEED` (section 4): true from a local-reset request until the three bytes have been returned.
  def feeding? : Bool
    @reset_pending || @owed > 0
  end

  # The stop address, (R3 << 8) | R2.
  def stop_address : UInt16
    (@r3.to_u16 << 8) | @r2
  end

  # The byte a local reset still owes: R1, then R2, then R3, cleared as R3 is taken.
  def take_owed_byte : UInt8
    value = case @owed
            when 3 then @r1
            when 2 then @r2
            else        @r3
            end
    @owed -= 1
    if @owed == 0
      @r1 = @r2 = @r3 = 0_u8
      @injecting = false
    end
    value
  end

  def paging_locked? : Bool
    (@port_7ffd & 0x20) != 0
  end

  def write_protected? : Bool
    (@r0 & 0x08) != 0
  end

  def out_disabled? : Bool
    (@r0 & 0x10) != 0
  end

  # The bank seen at `address` (section 3): 0, 5, 2, or #7FFD bits 2-0.
  @[AlwaysInline]
  def bank_at(address : UInt16) : Int32
    case address >> 14
    when 0 then 0
    when 1 then 5
    when 2 then 2
    else        (@port_7ffd & 7).to_i32
    end
  end

  # The heap cell of `bank` + `offset` in this module's window, or -1 when it is not in the heap.
  @[AlwaysInline]
  def cell(bank : Int32, offset : Int32) : Int32
    Spectrum::ZxPoly::Board.cell(@r0, bank, offset)
  end

  # The bank the video controller shows for this module: 5, or 7 when #7FFD bit 3 is set.
  def screen_bank : Int32
    (@port_7ffd & 0x08) != 0 ? 7 : 5
  end
end
