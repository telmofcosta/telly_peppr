require "spec"
require "../../src/api"

private def make_emulator : Api::TellyPeppr
  Api::TellyPeppr.new("48k")
end

# Loads a small program at 0x8000 (uncontended RAM) and points PC there.
private def with_program(bytes : Array(UInt8), origin : UInt16 = 0x8000_u16) : Api::TellyPeppr
  emu = make_emulator
  bytes.each_with_index do |byte, i|
    emu.cpu.memory.write((origin &+ i).to_u16, byte)
  end
  emu.cpu.pc = origin
  emu
end

describe Api::Debugger do
  describe "#add_pc_break / #run_until_break" do
    it "stops at the first PC breakpoint" do
      # NOP, NOP, NOP, NOP - we'll break at PC = origin+2.
      emu = with_program([0x00_u8, 0x00_u8, 0x00_u8, 0x00_u8])
      emu.debugger.add_pc_break(0x8002_u16)
      info = emu.debugger.run_until_break(emu, max_tstates: 10_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::PCBreak)
      info.pc.should eq(0x8002_u16)
      emu.cpu.pc.should eq(0x8002_u16) # CPU did NOT execute the breakpoint instruction
    end

    it "returns MaxTStates when the budget runs out" do
      # JR -2 (infinite loop) at $8000.
      emu = with_program([0x18_u8, 0xFE_u8])
      info = emu.debugger.run_until_break(emu, max_tstates: 1_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::MaxTStates)
    end

    it "breakpoints can be removed" do
      emu = with_program([0x00_u8, 0x00_u8, 0x00_u8, 0x00_u8])
      id = emu.debugger.add_pc_break(0x8002_u16)
      emu.debugger.remove(id).should be_true
      info = emu.debugger.run_until_break(emu, max_tstates: 1_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::MaxTStates)
    end
  end

  describe "#add_mem_watch" do
    it "fires on a memory write" do
      # LD A,$42 ; LD ($9000),A ; HALT
      emu = with_program([
        0x3E_u8, 0x42_u8,
        0x32_u8, 0x00_u8, 0x90_u8,
        0x76_u8,
      ])
      emu.debugger.add_mem_watch(0x9000_u16, kind: Api::Debugger::WatchKind::Write)
      info = emu.debugger.run_until_break(emu, max_tstates: 10_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::MemWrite)
      info.addr.should eq(0x9000_u16)
      info.value.should eq(0x42_u8)
    end

    it "fires on a memory read" do
      emu = with_program([
        0x3A_u8, 0x00_u8, 0x90_u8, # LD A,($9000)
        0x76_u8,                   # HALT
      ])
      emu.cpu.memory.write(0x9000_u16, 0x55_u8)
      emu.debugger.add_mem_watch(0x9000_u16, kind: Api::Debugger::WatchKind::Read)
      info = emu.debugger.run_until_break(emu, max_tstates: 10_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::MemRead)
      info.addr.should eq(0x9000_u16)
    end
  end

  describe "#add_io_break" do
    it "fires on an OUT" do
      # LD A,7 ; OUT ($FE),A ; HALT
      emu = with_program([
        0x3E_u8, 0x07_u8,
        0xD3_u8, 0xFE_u8,
        0x76_u8,
      ])
      emu.debugger.add_io_break(0x07FE_u16, port_mask: 0x00FF_u16, kind: Api::Debugger::WatchKind::Write)
      info = emu.debugger.run_until_break(emu, max_tstates: 10_000_i64)
      info.reason.should eq(Api::Debugger::StopReason::IOWrite)
    end
  end

  describe "#step_over" do
    it "steps over a CALL" do
      # CALL $9000 ; HALT  ;  $9000: RET
      emu = with_program([0xCD_u8, 0x00_u8, 0x90_u8, 0x76_u8])
      emu.cpu.memory.write(0x9000_u16, 0xC9_u8) # RET
      emu.cpu.sp = 0xFFF0_u16

      info = emu.debugger.step_over(emu)
      # After step_over, PC should be past the CALL (at the HALT).
      emu.cpu.pc.should eq(0x8003_u16)
      info.reason.should eq(Api::Debugger::StopReason::PCBreak)
    end

    it "single-steps a non-CALL instruction" do
      emu = with_program([0x00_u8, 0x00_u8])
      emu.debugger.step_over(emu)
      emu.cpu.pc.should eq(0x8001_u16)
    end
  end

  describe "trace" do
    it "records executed PCs when enabled" do
      emu = with_program([0x00_u8, 0x00_u8, 0x00_u8, 0x76_u8])
      emu.debugger.trace_enabled = true
      emu.debugger.run_until_break(emu, max_tstates: 1_000_i64, stop_on_halt: true)
      pcs = emu.debugger.recent_trace(10).map(&.pc)
      pcs.first.should eq(0x8000_u16)
      pcs.includes?(0x8001_u16).should be_true
    end
  end
end

describe Api::TellyPeppr do
  describe "#tape_state" do
    it "returns nil when no tape is loaded" do
      emu = make_emulator
      emu.tape_state.should be_nil
    end

    it "reports pulse position and segment for a loaded tape" do
      emu = make_emulator
      tape = Spectrum::Tape::Cassette.new
      seg = Spectrum::Tape::Segment.new(name: "test", block_type: 0_u8,
        pulse_start: 0, pulse_count: 3, data_size: 0)
      tape.add_segment(seg)
      tape.add_pulse(2168_i64)
      tape.add_pulse(2168_i64)
      tape.add_pulse(2168_i64)
      emu.ula.tape = tape
      tape.play(emu.tstates)

      state = emu.tape_state.not_nil!
      state[:playing].should be_true
      state[:pulse_count].should eq(3)
      state[:segment_name].should eq("test")
      state[:current_pulse_duration].should eq(2168_i64)
    end
  end

  describe "#ula_state" do
    it "reports border, beeper, and beam position" do
      emu = make_emulator
      state = emu.ula_state
      state[:border_color].should eq(7_u8)
      state[:frame_tstate].should be >= 0
    end
  end

  describe "#paging_state" do
    it "returns nil for 48K" do
      emu = make_emulator
      emu.paging_state.should be_nil
    end

    it "reports paging fields for 128K" do
      emu = Api::TellyPeppr.new("128k")
      state = emu.paging_state.not_nil!
      state[:rom_bank].should be_a(UInt8)
      state[:slot3_page].should be_a(UInt8)
    end
  end
end
