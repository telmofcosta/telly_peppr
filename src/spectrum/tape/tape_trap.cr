# ROM `LD-BYTES` tape trap.
#
# When the CPU is about to execute the first instruction of the 48K ROM's
# `LD-BYTES` routine at $0556, this module short-circuits the load: the
# next standard-speed block is read straight out of `Spectrum::Tape::Cassette`,
# its payload is written to (IX), the exit flags are set per the ROM's
# contract, the return address is popped off the stack, and PC is set
# to it. The ROM routine never runs and the trap consumes zero T-states.
#
# Activation guard (checked by the installer in `Api::TellyPeppr`):
#   - `Api::TellyPeppr#tape_traps_enabled` is true
#   - `cpu.pc == TRAP_ADDR`
#   - `memory.trap_rom_active?` (the 48K BASIC ROM is paged at $0000)
#   - a tape is inserted
#
# Match policy (conservative): the trap fires only when the next standard
# block's flag matches `A` and its payload size matches `DE`. Anything
# else falls through to real-time pulse playback so partial-length custom
# uses of `LD-BYTES` behave as on hardware.
#
# Auto-play: if the matching block is present but the tape is stopped,
# the trap starts it. This makes `LOAD ""` work without the user pressing
# Play first.
#
# `LD-BYTES` ABI quick-ref:
#   In:  A  = expected flag ($00 header / $FF data)
#        F.CY = 1 load / 0 verify
#        IX = destination
#        DE = byte count (excludes flag and checksum)
#   Out: F.CY = 1 on success, 0 on failure
#        IX += bytes copied
#        DE = 0 on success
#        SP += 2, PC = popped return address
#
# Interrupts (DI/EI inside `LD-BYTES`) are not touched: trapping at entry
# means neither ran, so the state at exit equals the state at entry.
module Spectrum::Tape::Trap
  TRAP_ADDR = 0x0556_u16

  # CY (carry), Z (zero) flag bits in the Z80 F register.
  CY_BIT = 0x01_u8
  Z_BIT  = 0x40_u8

  # Attempts the trap. Returns true when intercepted (caller skips normal
  # dispatch); false to fall through to real-time playback.
  def self.try_load_bytes(cpu : Z80::CPU,
                          memory : Z80::MemoryBus,
                          tape : Spectrum::Tape::Cassette) : Bool
    found = tape.next_standard_block_at_or_after_position
    return false if found.nil?
    segment_index, block = found
    data = block.data
    return false if data.size < 2

    flag = data[0]
    payload_size = data.size - 2 # exclude flag byte and checksum byte

    expected_flag = cpu.a
    return false if flag != expected_flag

    requested = cpu.de.to_i32
    return false if requested != payload_size

    is_load = (cpu.f & CY_BIT) != 0
    dest = cpu.ix

    if is_load
      payload_size.times do |i|
        memory.write(dest &+ i.to_u16, data[i + 1])
      end
    else
      # Verify mode. The ROM compares each byte against (IX+i) and sets CY=0 on mismatch. We emulate
      # the same: bail out as soon as a mismatch is seen.
      payload_size.times do |i|
        if memory.read(dest &+ i.to_u16) != data[i + 1]
          mark_failure(cpu)
          finalise(cpu, memory, tape, segment_index)
          return true
        end
      end
    end

    # XOR all bytes (flag + payload + checksum) should equal zero.
    parity = 0_u8
    data.each { |byte| parity ^= byte }

    if parity == 0_u8
      mark_success(cpu, dest, payload_size)
    else
      mark_failure(cpu)
    end

    finalise(cpu, memory, tape, segment_index)
    true
  end

  private def self.mark_success(cpu : Z80::CPU, dest : UInt16, count : Int32) : Nil
    cpu.f = (cpu.f | CY_BIT) & ~Z_BIT
    cpu.ix = dest &+ count.to_u16
    cpu.de = 0_u16
  end

  private def self.mark_failure(cpu : Z80::CPU) : Nil
    cpu.f = cpu.f & ~CY_BIT
  end

  # Auto-plays the tape if stopped, advances past the consumed block, then
  # performs a `RET` (pop SP, set PC).
  #
  # Auto-stop policy (Fuse-style): if the tape was not already playing on
  # entry, the trap auto-resumed it - so we also stop it again after
  # consuming the block. Multi-load demos (e.g. `ultraviolet-gamma2.4.tap`)
  # then sit silent between scenes until the next `LD-BYTES` call re-fires
  # the trap, instead of streaming pilot tones from the next block while
  # the demo is running. If the user pressed Play manually, the tape was
  # already playing on entry - we leave it running so the user's explicit
  # request is honoured (e.g. tapes with custom loaders that follow ROM
  # blocks and need continuous pulses).
  private def self.finalise(cpu : Z80::CPU,
                            memory : Z80::MemoryBus,
                            tape : Spectrum::Tape::Cassette,
                            segment_index : Int32) : Nil
    unless tape.playing?
      tape.resume(cpu.tstates)
      tape.autostarted_by_trap = true
    end
    tape.consume_segment(segment_index, cpu.tstates)
    tape.playing = false if tape.autostarted_by_trap?
    lo = memory.read(cpu.sp).to_u16
    hi = memory.read(cpu.sp &+ 1).to_u16
    cpu.sp = cpu.sp &+ 2
    cpu.pc = (hi << 8) | lo
  end
end
