require "spec"
require "../../src/api"

# Builds a synthetic standard-speed block: flag byte + payload + XOR checksum.
private def make_block(flag : UInt8, payload : Bytes) : Bytes
  data = Bytes.new(payload.size + 2)
  data[0] = flag
  payload.size.times { |i| data[i + 1] = payload[i] }
  parity = data[0]
  payload.size.times { |i| parity ^= payload[i] }
  data[payload.size + 1] = parity
  data
end

# Builds a synthetic tape with one standard-speed segment + block. Pulses are irrelevant for
# trap-only tests - we still seed a small pulse array so `pulse_index` has somewhere to land and
# `consume_segment` has something to advance past.
private def make_tape(flag : UInt8, payload : Bytes) : Spectrum::Tape::Cassette
  tape = Spectrum::Tape::Cassette.new
  pulse_start = tape.pulses.size
  4.times { tape.add_pulse(100) }
  pulse_count = tape.pulses.size - pulse_start
  tape.add_segment(Spectrum::Tape::Segment.new(
    "test", 0x10_u8, pulse_start, pulse_count, payload.size + 2))
  tape.add_block(make_block(flag, payload))
  tape
end

describe Spectrum::Tape::Trap do
  describe ".try_load_bytes" do
    it "loads a header block when A and DE match" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(17) { |i| (i + 1).to_u8 } # 17 bytes is the header size
      tape = make_tape(0x00_u8, payload)
      emu.ula.tape = tape

      emu.cpu.a = 0x00_u8                          # expecting header flag
      emu.cpu.f = (emu.cpu.f | 0x01_u8) & ~0x40_u8 # CY=1 (load), Z=0
      emu.cpu.ix = 0xC000_u16                      # destination in uncontended RAM
      emu.cpu.de = 17_u16
      emu.cpu.sp = 0xFF00_u16

      # Place a return address on the stack - the trap should pop it.
      emu.cpu.memory.write(0xFF00_u16, 0x34_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x12_u8)

      fired = Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape)
      fired.should be_true

      # Payload landed at (IX) intact.
      17.times do |i|
        emu.cpu.memory.read((0xC000_u16 &+ i.to_u16)).should eq(payload[i])
      end
      # IX advanced by the byte count, DE zeroed.
      emu.cpu.ix.should eq(0xC011_u16)
      emu.cpu.de.should eq(0_u16)
      # CY=1 success, Z=0.
      (emu.cpu.f & 0x01_u8).should eq(0x01_u8)
      (emu.cpu.f & 0x40_u8).should eq(0x00_u8)
      # RET happened: PC = popped, SP += 2.
      emu.cpu.pc.should eq(0x1234_u16)
      emu.cpu.sp.should eq(0xFF02_u16)
      # Tape advanced past the consumed segment.
      tape.pulse_index.should eq(4)
    end

    it "falls through when the flag byte does not match" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(17) { 0_u8 }
      tape = make_tape(0xFF_u8, payload) # data block on tape
      emu.ula.tape = tape

      emu.cpu.a = 0x00_u8 # asking for header
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 17_u16
      pc_before = emu.cpu.pc
      sp_before = emu.cpu.sp

      Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape).should be_false
      emu.cpu.pc.should eq(pc_before)
      emu.cpu.sp.should eq(sp_before)
      tape.pulse_index.should eq(0)
    end

    it "falls through when DE does not match the block payload size" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(17) { 0_u8 }
      tape = make_tape(0x00_u8, payload)
      emu.ula.tape = tape

      emu.cpu.a = 0x00_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 16_u16 # one byte short

      Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape).should be_false
      tape.pulse_index.should eq(0)
    end

    it "matches the segment the tape is already inside (regression: " \
       "Dizzy III 2nd block was being skipped because the tape drifts a " \
       "few pulses into the segment between trap calls)" do
      emu = Api::TellyPeppr.new("48k")
      tape = Spectrum::Tape::Cassette.new
      # Two segments: 10 pulses each. We'll position the cursor a few
      # pulses inside segment #1 and expect the trap to still match it.
      10.times { tape.add_pulse(100) }
      tape.add_segment(Spectrum::Tape::Segment.new("seg0", 0x10_u8, 0, 10, 19))
      tape.add_block(make_block(0x00_u8, Bytes.new(17, 0_u8)))
      10.times { tape.add_pulse(100) }
      tape.add_segment(Spectrum::Tape::Segment.new("seg1", 0x10_u8, 10, 10, 3))
      payload = Bytes.new(1) { 0xBE_u8 }
      tape.add_block(make_block(0xFF_u8, payload))
      emu.ula.tape = tape

      # Play through 13 pulses (10 in segment #0 + 3 into segment #1) so
      # the cursor lands inside segment #1 - mirrors the real scenario
      # where the ROM reads $FE for unrelated reasons between trap calls.
      tape.play(0_i64)
      tape.ear_bit(1300_i64)
      tape.pulse_index.should eq(13)

      found = tape.next_standard_block_at_or_after_position
      found.should_not be_nil
      seg_idx, block = found.not_nil!
      seg_idx.should eq(1)
      block.data[0].should eq(0xFF_u8)
    end

    it "auto-plays the tape if it is stopped at a matching block" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(1) { 0xAA_u8 }
      tape = make_tape(0xFF_u8, payload)
      emu.ula.tape = tape

      tape.playing?.should be_false

      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 1_u16
      emu.cpu.sp = 0xFF00_u16
      emu.cpu.memory.write(0xFF00_u16, 0x00_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x80_u8)

      Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape).should be_true
      emu.cpu.memory.read(0xC000_u16).should eq(0xAA_u8)
    end

    it "auto-stops the tape after consuming a block if it auto-started it " \
       "(Fuse-style: lets multi-load demos sit silent between scenes)" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(1) { 0xAA_u8 }
      tape = make_tape(0xFF_u8, payload)
      # Pad pulses past the consumed segment so `consume_segment` doesn't
      # naturally stop the tape on end-of-pulses - we want the autostop
      # logic to be what halts it, not running out of tape.
      4.times { tape.add_pulse(100) }
      emu.ula.tape = tape

      tape.playing?.should be_false

      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 1_u16
      emu.cpu.sp = 0xFF00_u16
      emu.cpu.memory.write(0xFF00_u16, 0x00_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x80_u8)

      Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape).should be_true
      tape.playing?.should be_false
      tape.autostarted_by_trap?.should be_true
    end

    it "keeps the tape playing after a trap if the user pressed Play manually" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(1) { 0xAA_u8 }
      tape = make_tape(0xFF_u8, payload)
      # Pad pulses past the segment so `consume_segment` doesn't naturally
      # stop the tape on reaching end-of-pulses (which would mask the flag's
      # effect). Mirrors a real multi-block tape where pulses continue.
      4.times { tape.add_pulse(100) }
      emu.ula.tape = tape

      # Simulate the user pressing Play in the UI.
      tape.resume(emu.cpu.tstates)
      tape.playing?.should be_true
      tape.autostarted_by_trap?.should be_false

      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 1_u16
      emu.cpu.sp = 0xFF00_u16
      emu.cpu.memory.write(0xFF00_u16, 0x00_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x80_u8)

      Spectrum::Tape::Trap.try_load_bytes(emu.cpu, emu.cpu.memory, tape).should be_true
      tape.playing?.should be_true
      tape.autostarted_by_trap?.should be_false
    end
  end

  describe "128K / +2 ROM-page gating" do
    it "stays dormant on 128K boot (editor ROM 0 paged)" do
      emu = Api::TellyPeppr.new("128k")
      payload = Bytes.new(3) { 0_u8 }
      tape = make_tape(0xFF_u8, payload)
      emu.ula.tape = tape

      mem128k = emu.cpu.memory.as(Spectrum::Memory::Memory128K)
      # Fresh 128K boot: $7FFD = 0, ROM 0 (the editor) is paged.
      mem128k.trap_rom_active?.should be_false

      emu.cpu.pc = Spectrum::Tape::Trap::TRAP_ADDR
      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.de = 3_u16
      pulse_index_before = tape.pulse_index

      emu.cpu.step

      tape.pulse_index.should eq(pulse_index_before)
    end

    it "fires when ROM 1 (48K BASIC) is paged at $0000" do
      emu = Api::TellyPeppr.new("128k")
      payload = Bytes.new(3) { |i| (0x50 + i).to_u8 }
      tape = make_tape(0xFF_u8, payload)
      emu.ula.tape = tape

      mem128k = emu.cpu.memory.as(Spectrum::Memory::Memory128K)
      # Page ROM 1 in (48K BASIC) by writing $10 to $7FFD.
      mem128k.write_port_7ffd(0x10_u8)
      mem128k.trap_rom_active?.should be_true

      emu.cpu.pc = Spectrum::Tape::Trap::TRAP_ADDR
      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 3_u16
      emu.cpu.sp = 0xFF00_u16
      emu.cpu.memory.write(0xFF00_u16, 0x00_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x80_u8)
      emu.cpu.memory.write(0x8000_u16, 0x00_u8)
      emu.cpu.memory.write(0x8001_u16, 0x00_u8)

      emu.cpu.step

      emu.cpu.memory.read(0xC000_u16).should eq(0x50_u8)
      emu.cpu.memory.read(0xC001_u16).should eq(0x51_u8)
      emu.cpu.memory.read(0xC002_u16).should eq(0x52_u8)
      emu.cpu.pc.should eq(0x8001_u16)
    end
  end

  describe "+2A / +3 ROM-page gating" do
    it "stays dormant on +3 boot (ROM 0, editor)" do
      emu = Api::TellyPeppr.new("+3")
      memplus3 = emu.cpu.memory.as(Spectrum::Memory::MemoryPlus3)
      memplus3.trap_rom_active?.should be_false
    end

    it "fires when ROM 3 (48K BASIC) is paged: $7FFD bit 4 + $1FFD bit 2" do
      emu = Api::TellyPeppr.new("+3")
      memplus3 = emu.cpu.memory.as(Spectrum::Memory::MemoryPlus3)
      memplus3.write_port_7ffd(0x10_u8) # rom_index low bit = 1
      memplus3.write_port_1ffd(0x04_u8) # rom_index high bit = 1 → ROM 3
      memplus3.trap_rom_active?.should be_true
    end

    it "stays dormant in special all-RAM mode regardless of ROM-select bits" do
      emu = Api::TellyPeppr.new("+3")
      memplus3 = emu.cpu.memory.as(Spectrum::Memory::MemoryPlus3)
      # ROM-select bits would otherwise pick ROM 3 - but bit 0 of $1FFD
      # forces all-RAM, so slot 0 is RAM and $0556 is not the loader.
      memplus3.write_port_7ffd(0x10_u8)
      memplus3.write_port_1ffd(0x05_u8)
      memplus3.trap_rom_active?.should be_false
    end

    it "stays dormant when ROM 2 (+3DOS) is paged" do
      emu = Api::TellyPeppr.new("+3")
      memplus3 = emu.cpu.memory.as(Spectrum::Memory::MemoryPlus3)
      memplus3.write_port_1ffd(0x04_u8) # rom_index = 2 (+3DOS)
      memplus3.trap_rom_active?.should be_false
    end

    it "fires on +2A as well (same memory class)" do
      emu = Api::TellyPeppr.new("+2A")
      memplus3 = emu.cpu.memory.as(Spectrum::Memory::MemoryPlus3)
      memplus3.write_port_7ffd(0x10_u8)
      memplus3.write_port_1ffd(0x04_u8)
      memplus3.trap_rom_active?.should be_true
    end
  end

  describe "Api::TellyPeppr hook" do
    it "fires the trap when PC reaches LD-BYTES and traps are enabled" do
      emu = Api::TellyPeppr.new("48k")
      payload = Bytes.new(3) { |i| (0x40 + i).to_u8 }
      tape = make_tape(0xFF_u8, payload)
      emu.ula.tape = tape

      emu.cpu.pc = Spectrum::Tape::Trap::TRAP_ADDR
      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.ix = 0xC000_u16
      emu.cpu.de = 3_u16
      emu.cpu.sp = 0xFF00_u16
      emu.cpu.memory.write(0xFF00_u16, 0x00_u8)
      emu.cpu.memory.write(0xFF01_u16, 0x80_u8) # return into RAM at $8000

      # Pre-seed two NOPs at the return address so the post-trap step has something benign to fetch.
      emu.cpu.memory.write(0x8000_u16, 0x00_u8)
      emu.cpu.memory.write(0x8001_u16, 0x00_u8)

      emu.cpu.step

      emu.cpu.memory.read(0xC000_u16).should eq(0x40_u8)
      emu.cpu.memory.read(0xC001_u16).should eq(0x41_u8)
      emu.cpu.memory.read(0xC002_u16).should eq(0x42_u8)
      # The step also consumed the first NOP at $8000 after the trap returned,
      # so PC is past the RET target by one byte.
      emu.cpu.pc.should eq(0x8001_u16)
    end

    it "stays dormant when tape_traps_enabled is false" do
      emu = Api::TellyPeppr.new("48k")
      emu.tape_traps_enabled = false
      payload = Bytes.new(3) { 0_u8 }
      tape = make_tape(0xFF_u8, payload)
      emu.ula.tape = tape

      emu.cpu.pc = Spectrum::Tape::Trap::TRAP_ADDR
      emu.cpu.a = 0xFF_u8
      emu.cpu.f = (emu.cpu.f | 0x01_u8)
      emu.cpu.de = 3_u16
      pulse_index_before = tape.pulse_index

      # Run one instruction - should just execute the real ROM instruction at $0556 (`INC D`, the
      # LD-BYTES prologue's first opcode) and advance PC by one.
      emu.cpu.step

      emu.cpu.pc.should eq(Spectrum::Tape::Trap::TRAP_ADDR + 1)
      tape.pulse_index.should eq(pulse_index_before)
    end
  end
end
