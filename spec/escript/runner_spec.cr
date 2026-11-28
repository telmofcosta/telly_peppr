require "spec"
require "../../src/escript"

private def with_tmp_dir(&)
  dir = File.join(Dir.tempdir, "escript-test-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    Dir.glob(File.join(dir, "*")).each { |path| File.delete(path) if File.file?(path) }
    Dir.delete(dir) if Dir.exists?(dir)
  end
end

describe Escript::Runner do
  it "runs a minimal headless script and exits cleanly" do
    with_tmp_dir do |_dir|
      script_src = <<-ESC
        machine 48k
        @F2 stop
        ESC
      script = Escript::Parser.parse(script_src, "<test>", headless: true)
      io = IO::Memory.new
      exit_code = Escript::Runner.run_headless(script, stderr: io)
      exit_code.should eq(0)
      io.to_s.should contain("Stopped")
    end
  end

  it "fires dump-screen and writes a PNG file" do
    with_tmp_dir do |dir|
      png_path = File.join(dir, "out.png")
      script_src = <<-ESC
        machine 48k
        @F1 dump-screen #{png_path}
        @F2 stop
        ESC
      script = Escript::Parser.parse(script_src, "<test>", headless: true)
      Escript::Runner.run_headless(script, stderr: IO::Memory.new)
      File.exists?(png_path).should be_true
      File.size(png_path).should be > 0
    end
  end

  it "fires save-snapshot and writes a JSON file" do
    with_tmp_dir do |dir|
      json_path = File.join(dir, "snap.json")
      script_src = <<-ESC
        machine 48k
        @F1 save-snapshot #{json_path}
        @F2 stop
        ESC
      script = Escript::Parser.parse(script_src, "<test>", headless: true)
      Escript::Runner.run_headless(script, stderr: IO::Memory.new)
      File.exists?(json_path).should be_true
      content = File.read(json_path)
      content.should contain(%("model": "48k"))
      content.should contain(%("pc":))
    end
  end

  it "fires dump-mem and writes the requested byte range" do
    with_tmp_dir do |dir|
      bin_path = File.join(dir, "rom.bin")
      script_src = <<-ESC
        machine 48k
        @F1 dump-mem 0x0000:16 #{bin_path}
        @F2 stop
        ESC
      script = Escript::Parser.parse(script_src, "<test>", headless: true)
      Escript::Runner.run_headless(script, stderr: IO::Memory.new)
      File.exists?(bin_path).should be_true
      File.size(bin_path).should eq(16)
      # 48K ROM byte 0 is 0xF3 (DI). Sanity check the file looks like the ROM.
      File.read(bin_path).bytes[0].should eq(0xF3)
    end
  end

  # Stdout sink ("-" path) - lets escripts produce output for golden-file
  # tests and ad-hoc smoke pipelines without scattering temp files.
  it "routes save-snapshot output to stdout when path is \"-\"" do
    script_src = <<-ESC
      machine 48k
      @F1 save-snapshot -
      @F2 stop
      ESC
    script = Escript::Parser.parse(script_src, "<test>", headless: true)
    captured = IO::Memory.new
    Escript::Runner.run_headless(script, stderr: IO::Memory.new, stdout: captured)
    captured.to_s.should contain(%("model": "48k"))
    captured.to_s.should contain(%("pc":))
  end

  it "routes dump-mem output to stdout when path is \"-\"" do
    script_src = <<-ESC
      machine 48k
      @F1 dump-mem 0x0000:4 -
      @F2 stop
      ESC
    script = Escript::Parser.parse(script_src, "<test>", headless: true)
    captured = IO::Memory.new
    Escript::Runner.run_headless(script, stderr: IO::Memory.new, stdout: captured)
    bytes = captured.to_slice
    bytes.size.should eq(4)
    bytes[0].should eq(0xF3) # 48K ROM byte 0 is DI
  end

  it "stops at PC when stop-at-pc is set" do
    # Power-on PC=0; after one frame, ROM is past 0x0000. Use an address the ROM passes through
    # during boot - 0x11CB is a known label in the 48K ROM (MAIN-1 entry, called early).
    script_src = <<-ESC
      machine 48k
      stop-at-pc 0x11CB
      @F600 stop
      ESC
    script = Escript::Parser.parse(script_src, "<test>", headless: true)
    io = IO::Memory.new
    Escript::Runner.run_headless(script, stderr: io)
    io.to_s.should contain("Stopped at PC=$11CB")
  end

  it "saves a .z80 at the stop-at-pc hit with save-snapshot=" do
    path = File.tempname("stop-at-pc", ".z80")
    begin
      script = Escript::Parser.parse(<<-ESC, "<test>", headless: true)
        machine 48k
        stop-at-pc 0x11CB save-snapshot=#{path}
        @F600 stop
        ESC
      io = IO::Memory.new
      Escript::Runner.run_headless(script, stderr: io)
      io.to_s.should contain("Stopped at PC=$11CB")
      # v2/v3 header: the real PC is the little-endian word at offset 32.
      bytes = File.read(path).to_slice
      (bytes[32].to_u16 | (bytes[33].to_u16 << 8)).should eq(0x11CB_u16)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "saves a .sna at the stop-at-pc hit, with the PC on the stack" do
    path = File.tempname("stop-at-pc", ".sna")
    begin
      script = Escript::Parser.parse(<<-ESC, "<test>", headless: true)
        machine 48k
        stop-at-pc 0x11CB save-snapshot=#{path}
        @F600 stop
        ESC
      io = IO::Memory.new
      Escript::Runner.run_headless(script, stderr: io)
      io.to_s.should contain("Stopped at PC=$11CB")
      bytes = File.read(path).to_slice
      # The 48K .sna is a 27-byte header and the 48K of RAM; it has no PC field, the PC is the
      # word the snapshot pushes on the stack (SP is the little-endian word at offset 23).
      bytes.size.should eq(49179)
      sp = bytes[23].to_i | (bytes[24].to_i << 8)
      sp.should be >= 0x4000
      stack = 27 + sp - 0x4000
      (bytes[stack].to_u16 | (bytes[stack + 1].to_u16 << 8)).should eq(0x11CB_u16)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "saves a .szx at the stop-at-pc hit, and it loads back at that PC" do
    path = File.tempname("stop-at-pc", ".szx")
    begin
      script = Escript::Parser.parse(<<-ESC, "<test>", headless: true)
        machine 48k
        stop-at-pc 0x11CB save-snapshot=#{path}
        @F600 stop
        ESC
      io = IO::Memory.new
      Escript::Runner.run_headless(script, stderr: io)
      io.to_s.should contain("Stopped at PC=$11CB")
      bytes = File.read(path).to_slice
      # The 8-byte SZX header starts with "ZXST" (szx.md).
      bytes[0, 4].should eq(Bytes[0x5A, 0x58, 0x53, 0x54])
      emu = Api::TellyPeppr.new("48k")
      emu.load_file(path)
      emu.cpu.pc.should eq(0x11CB_u16)
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "writes no snapshot of any format when the stop-at-pc address is never reached" do
    with_tmp_dir do |dir|
      paths = ["bp.z80", "bp.sna", "bp.szx"].map { |name| File.join(dir, name) }
      paths.each do |path|
        script = Escript::Parser.parse(<<-ESC, "<test>", headless: true)
          machine 48k
          stop-at-pc 0x4000 save-snapshot=#{path}
          @F5 stop
          ESC
        Escript::Runner.run_headless(script, stderr: IO::Memory.new)
        File.exists?(path).should be_false
      end
    end
  end

  it "writes no .z80 when the stop-at-pc address is never reached" do
    path = File.tempname("stop-at-pc", ".z80")
    begin
      # 0x4000 is screen RAM; the ROM never executes there during boot.
      script = Escript::Parser.parse(<<-ESC, "<test>", headless: true)
        machine 48k
        stop-at-pc 0x4000 save-snapshot=#{path}
        @F5 stop
        ESC
      io = IO::Memory.new
      Escript::Runner.run_headless(script, stderr: io)
      io.to_s.should contain("Stopped at T=")
      File.exists?(path).should be_false
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "fires press as down + queued release" do
    # Hold ENTER for 5 frames (default) then verify release happened.
    script_src = <<-ESC
      machine 48k
      @F1 press ENTER
      @F30 stop
      ESC
    script = Escript::Parser.parse(script_src, "<test>", headless: true)
    Escript::Runner.run_headless(script, stderr: IO::Memory.new)
    # No assertion failure means press fire+release ran without error.
  end

  it "drives 48K BASIC into LOAD \"\" and reaches the tape loader" do
    # End-to-end regression for headless tape-loading. Pressing keys before the 48K ROM finishes its
    # memory test silently drops them, leaving BASIC at the K cursor with no LOAD command issued.
    # This test fires the LOAD sequence after BASIC settles, plays the tape, and asserts the CPU
    # reaches the LD-BYTES ROM routine ($0556) - proving the LOAD command actually executed and the
    # tape edge-detection started.
    script_src = <<-ESC
      machine 48k
      tape "assets/tests/flower/flower.tap"
      stop-at-pc 0x0556
      @F260 press J
      @F270 press SYMBOL+P
      @F280 press SYMBOL+P
      @F290 press ENTER
      @F300 tape-play
      @F1000 stop
      ESC
    script = Escript::Parser.parse(script_src, "<test>", headless: true)
    io = IO::Memory.new
    Escript::Runner.run_headless(script, stderr: io)
    io.to_s.should contain("Stopped at PC=$0556")
  end
end
