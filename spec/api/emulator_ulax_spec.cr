require "spec"
require "../../src/api"

private alias Vram = Spectrum::Ulax::Vram

# Boots a 48K machine, puts `program` at 0x8000 and attaches ULAX state built
# from `dux` (read after the machine's RAM, as a loaded snapshot would be).
private def ulax_machine(program : Array(UInt8), dux : String = "",
                         data : Hash(Int32, UInt8) = {} of Int32 => UInt8) : {Api::TellyPeppr, Spectrum::Ulax::State}
  emu = Api::TellyPeppr.new("48k")
  program.each_with_index { |byte, i| emu.cpu.memory.write((0x8000 + i).to_u16, byte) }
  data.each { |address, byte| emu.cpu.memory.write(address.to_u16, byte) }
  emu.cpu.pc = 0x8000_u16
  emu.cpu.sp = 0xF000_u16
  memory = emu.cpu.memory.as(Spectrum::Memory::RamMapped)
  state = Spectrum::Ulax::State.from_dux(dux, memory)
  emu.ulax = state
  {emu, state}
end

private def steps(emu : Api::TellyPeppr, count : Int32) : Nil
  count.times { emu.cpu.step }
end

describe "ULAX point machine" do
  it "writes eight ZXPaper and ZXInk pixels for a screen write in auto mode" do
    emu, state = ulax_machine([0x3E_u8, 0x80_u8, 0x32_u8, 0x00_u8, 0x40_u8])
    steps(emu, 2)
    state.vram.raw_pixel(5, 0, 7).should eq 0xF001
    state.vram.raw_pixel(5, 0, 6).should eq 0xF000
  end

  it "copies the pixels of the source with a ldi command" do
    program = [0x21_u8, 0x00_u8, 0x90_u8, 0x11_u8, 0x00_u8, 0x40_u8, 0xED_u8, 0xA0_u8]
    emu, state = ulax_machine(program, "809000 03E0 03E0 7FE0 7FE0 03E0 03E0 7FE0 7FE0\n108007 0111")
    steps(emu, 3)
    state.vram.raw_pixel(5, 0, 7).should eq 0x03E0
    state.vram.raw_pixel(5, 0, 5).should eq 0x7FE0
    state.vram.raw_pixel(5, 0, 0).should eq 0x7FE0
  end

  it "blocks the VRAM write with a command that does not write W" do
    emu, state = ulax_machine([0x3E_u8, 0x80_u8, 0x32_u8, 0x00_u8, 0x40_u8], "108002 0133")
    steps(emu, 2)
    state.vram.raw_pixel(5, 0, 7).should eq 0xF000
  end

  it "draws with the active colours a C0xx command sets" do
    emu, state = ulax_machine([0x3E_u8, 0x80_u8, 0x32_u8, 0x00_u8, 0x40_u8], "108000 C02A")
    steps(emu, 2)
    state.vram.raw_pixel(5, 0, 7).should eq Vram.standard_colour(10)
    state.vram.raw_pixel(5, 0, 6).should eq Vram.standard_colour(2)
  end

  it "colours a read through a permanent tag" do
    program = [0x00_u8, 0x3A_u8, 0x00_u8, 0x90_u8, 0x32_u8, 0x00_u8, 0x40_u8]
    dux = "108000 C088\n108001 0131\n108004 0113\n809000 fffc 7FE0 03E0"
    emu, state = ulax_machine(program, dux, {0x9000 => 0xF0_u8})
    steps(emu, 3)
    state.vram.raw_pixel(5, 0, 7).should eq 0x7FE0
    state.vram.raw_pixel(5, 0, 4).should eq 0x7FE0
    state.vram.raw_pixel(5, 0, 3).should eq 0x03E0
    state.vram.raw_pixel(5, 0, 0).should eq 0x03E0
  end

  it "rotates the pixels of a register left with a shift command" do
    program = [0x3A_u8, 0x00_u8, 0x90_u8, 0x07_u8, 0x32_u8, 0x00_u8, 0x40_u8]
    dux = "108000 0131\n108003 5533\n108004 0113\n809000 0001 0002 0003 0004 0005 0006 0007 0008"
    emu, state = ulax_machine(program, dux)
    steps(emu, 3)
    8.times { |k| state.vram.raw_pixel(5, 0, 7 - k).should eq(((k + 1) % 8) + 1) }
  end

  it "keeps pixels it does not write when the source is transparent" do
    program = [0x21_u8, 0x00_u8, 0x90_u8, 0x11_u8, 0x00_u8, 0x40_u8, 0xED_u8, 0xA0_u8]
    dux = "809000 FFFF FFFF 1111 1111 FFFF FFFF 1111 1111\n108007 0011"
    emu, state = ulax_machine(program, dux)
    before = state.vram.raw_pixel(5, 0, 7)
    steps(emu, 3)
    state.vram.raw_pixel(5, 0, 7).should eq before
    state.vram.raw_pixel(5, 0, 5).should eq 0x1111
  end

  it "loads the active colours into the palette ring" do
    emu, state = ulax_machine([0x00_u8, 0x00_u8, 0x00_u8], "108000 C02A CFEE")
    steps(emu, 3)
    state.vram.palette[0x7E00].should eq Vram.standard_colour(2)
    state.vram.palette[0xFE01].should eq Vram.standard_colour(10)
  end

  it "keeps pixels a C333 mark protects from a Spectrum write" do
    program = [0x3E_u8, 0x80_u8, 0x32_u8, 0x00_u8, 0x40_u8]
    dux = "804000 1111 2222 3333 4444 5555 6666 7777 8888\n104000 C333"
    emu, state = ulax_machine(program, dux)
    steps(emu, 2)
    state.vram.raw_pixel(5, 0, 7).should eq 0x1111
    state.vram.raw_pixel(5, 0, 0).should eq 0x8888
  end

  it "loads palette colours from the tag a register holds" do
    program = [0x3A_u8, 0x00_u8, 0x90_u8, 0x00_u8]
    dux = "808000 0 0\n108000 01F1\n108003 CF0F\n809000 fffd 7FE0 03E0"
    emu, state = ulax_machine(program, dux)
    steps(emu, 2)
    state.vram.palette[0x7E00].should eq 0x03E0
    state.vram.palette[0x7E01].should eq 0x7FE0
  end

  it "shifts the pixels of a memory byte right with a command that reads M and writes W" do
    program = [0x21_u8, 0x00_u8, 0x90_u8, 0xCB_u8, 0x3E_u8]
    dux = "809000 0001 0002 0003 0004 0005 0006 0007 0008\n108004 5A11"
    emu, state = ulax_machine(program, dux)
    steps(emu, 2)
    state.vram.raw_pixel(2, 0x1000, 7).should eq Vram::ZX_PAPER
    state.vram.raw_pixel(2, 0x1000, 6).should eq 1
    state.vram.raw_pixel(2, 0x1000, 0).should eq 7
  end

  it "runs the command at a prefix byte when the next M1 starts" do
    program = [0x21_u8, 0x00_u8, 0x90_u8, 0x7E_u8, 0x11_u8, 0x00_u8, 0x40_u8, 0xED_u8, 0xA0_u8]
    dux = "809000 0101 0102 0103 0104 0105 0106 0107 0108\n108003 0131\n108007 5FC3 0113"
    emu, state = ulax_machine(program, dux)
    steps(emu, 4)
    state.vram.raw_pixel(5, 0, 7).should eq 0x0108
    state.vram.raw_pixel(5, 0, 0).should eq 0x0101
  end

  it "shifts a register right through the carry pixel" do
    program = [0x3A_u8, 0x00_u8, 0x90_u8, 0x1F_u8, 0x32_u8, 0x00_u8, 0x40_u8]
    dux = "809000 0101 0102 0103 0104 0105 0106 0107 0108\n108000 0131\n108003 5C33\n108004 0113"
    emu, state = ulax_machine(program, dux)
    steps(emu, 3)
    state.vram.raw_pixel(5, 0, 7).should eq 0xF000
    state.vram.raw_pixel(5, 0, 6).should eq 0x0101
    state.vram.raw_pixel(5, 0, 0).should eq 0x0107
  end
end
