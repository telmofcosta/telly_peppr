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
