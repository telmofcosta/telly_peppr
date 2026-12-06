require "spec"
require "file_utils"
require "../../src/api"

# A .zxp whose four CPUs run INC A; JR -3 at 0x8000 (page 2) with interrupts off, in the setup
# the adapted games use: #3D00 0x91 (mode 4, slaves running, locked), R0 bases 0, 2, 4, 6.
private def spin_zxp : Bytes
  io = IO::Memory.new
  io.write_bytes(0xC0BA0100_u32, IO::ByteFormat::BigEndian)
  io.write_bytes(0_u32, IO::ByteFormat::BigEndian)
  io.write_byte(0x91_u8)
  io.write_byte(0x00_u8)
  4.times { |k| io.write(Bytes[0x30, (k * 2) | 0x10, 0, 0, 0]) }
  io.write(Bytes.new(11 * 8 + 12, 0_u8))
  4.times { io.write_bytes(0x8000_u16, IO::ByteFormat::BigEndian) }
  4.times { io.write_bytes(0xBF00_u16, IO::ByteFormat::BigEndian) }
  page = Bytes.new(0x4000, 0_u8)
  page[0] = 0x3C_u8
  page[1] = 0x18_u8
  page[2] = 0xFD_u8
  4.times do
    io.write_byte(1_u8)
    io.write_byte(2_u8)
    io.write(page)
  end
  io.to_slice
end

private def with_zxp(&)
  dir = File.tempname("zxpoly-spec")
  Dir.mkdir_p(dir)
  path = File.join(dir, "spin.zxp")
  File.write(path, spin_zxp)
  begin
    yield path, dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "Api::TellyPeppr zxpoly model" do
  it "builds a four-CPU board whose CPU0 is the emulator's CPU" do
    emu = Api::TellyPeppr.new("zxpoly")
    board = emu.board.should_not be_nil
    emu.cpu.should be(board.cpu(0))
    emu.ula.should be(board.ula)
    Api::TellyPeppr.family_for("zxpoly").should eq("zxpoly")
  end

  it "loads a .zxp and runs all four CPUs a frame at a time" do
    with_zxp do |path|
      emu = Api::TellyPeppr.new("zxpoly")
      emu.load_file(path)
      board = emu.board.not_nil!
      board.port_3d00.should eq(0x91)
      emu.run_frames(2)
      emu.ula_frame_boundary.should eq(2 * Spectrum::ZxPoly::Board::FRAME_TSTATES)
      (0..3).map { |k| {board.cpu(k).a, board.cpu(k).tstates} }.uniq!.size.should eq(1)
      board.cpu(3).a.should_not eq(0)
    end
  end

  it "refuses a .zxp on another model and another machine's snapshot on zxpoly" do
    with_zxp do |path|
      expect_raises(ArgumentError, /zxpoly/) { Api::TellyPeppr.new("48k").load_file(path) }
    end
    Spectrum::Snapshot::Detect.detect("game.zxp").not_nil!.accepted.should eq(["zxpoly"])
  end

  it "refuses to save a snapshot and does not start an RZX recording" do
    emu = Api::TellyPeppr.new("zxpoly")
    expect_raises(ArgumentError, /ZX-Poly/) { emu.save_state("x.szx") }
    expect_raises(ArgumentError, /ZX-Poly/) { emu.save_z80("x.z80") }
    expect_raises(ArgumentError, /ZX-Poly/) { emu.save_sna("x.sna") }
    emu.start_recording
    emu.recording?.should be_false
  end

  it "exports the 512x384 paper, or the 640x480 picture with the full border" do
    with_zxp do |path, dir|
      emu = Api::TellyPeppr.new("zxpoly")
      emu.load_file(path)
      emu.run_frames(1)
      paper = File.join(dir, "paper.png")
      full = File.join(dir, "full.png")
      emu.export_png(paper)
      emu.export_png(full, border_mode: Config::BorderMode::Full)
      StumpyPNG.read(paper).width.should eq(512)
      StumpyPNG.read(paper).height.should eq(384)
      StumpyPNG.read(full).width.should eq(640)
      StumpyPNG.read(full).height.should eq(480)
    end
  end

  it "stops at a CPU0 breakpoint" do
    with_zxp do |path|
      emu = Api::TellyPeppr.new("zxpoly")
      emu.load_file(path)
      emu.run_frames_until_pc(3, [0x8001_u16]).should eq(0x8001)
      emu.cpu.pc.should eq(0x8001)
    end
  end
end

describe "Api::TellyPeppr zxpoly Beta Disk" do
  it "takes .trd and .scl disks into the board's controller" do
    emu = Api::TellyPeppr.new("zxpoly")
    emu.beta_fdc.should be(emu.board.not_nil!.fdc)
    Spectrum::Snapshot::Detect.detect("game.trd").not_nil!.compatible?("zxpoly").should be_true
    Spectrum::Snapshot::Detect.detect("game.scl").not_nil!.default.should eq("pentagon")
  end
end
