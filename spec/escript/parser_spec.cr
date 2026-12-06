require "spec"
require "../../src/escript"

private def parse(source : String, headless : Bool = true) : Escript::Script
  Escript::Parser.parse(source, "<test>", headless)
end

private def expect_parse_error(source : String, headless : Bool = true) : Nil
  expect_raises(Escript::ParseError) do
    parse(source, headless)
  end
end

describe Escript::Parser do
  describe "header / structure" do
    it "requires the machine directive" do
      expect_parse_error("@F100 stop\n")
    end

    it "rejects an unknown machine value" do
      expect_parse_error <<-ESC
        machine 99k
        @F1 stop
        ESC
    end

    it "rejects directives appearing after an event" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 dump-screen out.png
        tape foo.tap
        @F200 stop
        ESC
    end

    it "rejects an unknown verb" do
      expect_parse_error <<-ESC
        machine 48k
        puts hi
        @F1 stop
        ESC
    end

    it "rejects an event verb without an anchor" do
      expect_parse_error <<-ESC
        machine 48k
        dump-screen out.png
        @F1 stop
        ESC
    end

    it "rejects a header verb with an anchor" do
      expect_parse_error <<-ESC
        machine 48k
        @F1 tape foo.tap
        @F2 stop
        ESC
    end

    it "accepts a minimal headless script" do
      s = parse <<-ESC
        machine 48k
        @F1 stop
        ESC
      s.machine.should eq("48k")
      s.events.size.should eq(1)
      s.has_unconditional_stop?.should be_true
    end
  end

  describe "anchors" do
    it "converts @F to T-states using the machine's frame length" do
      s = parse <<-ESC
        machine 48k
        @F1 stop
        ESC
      s.events[0].tstates.should eq(69_888_i64)
    end

    it "uses 70908 T-states/frame for 128k" do
      s = parse <<-ESC
        machine 128k
        @F1 stop
        ESC
      s.events[0].tstates.should eq(70_908_i64)
    end

    it "accepts hex anchors" do
      s = parse <<-ESC
        machine 48k
        @T0x1000 stop
        ESC
      s.events[0].tstates.should eq(0x1000_i64)
    end

    it "accepts $-prefixed hex" do
      s = parse <<-ESC
        machine 48k
        @T$1000 stop
        ESC
      s.events[0].tstates.should eq(0x1000_i64)
    end

    it "accepts underscored decimal" do
      s = parse <<-ESC
        machine 48k
        @T2_000_000 stop
        ESC
      s.events[0].tstates.should eq(2_000_000_i64)
    end

    it "supports relative anchors" do
      s = parse <<-ESC
        machine 48k
        @T1000 dump-screen a.png
        @+T500 stop
        ESC
      s.events.size.should eq(2)
      s.events[0].tstates.should eq(1000_i64)
      s.events[1].tstates.should eq(1500_i64)
    end

    it "rejects out-of-order anchors" do
      expect_parse_error <<-ESC
        machine 48k
        @T1000 dump-screen a.png
        @T500 stop
        ESC
    end

    it "rejects events scheduled after unconditional stop" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 stop
        @F200 dump-screen out.png
        ESC
    end
  end

  describe "headless termination rules" do
    it "rejects scripts without a stop event in headless mode" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 dump-screen out.png
        ESC
    end

    it "rejects multiple stop events" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 stop
        @F200 stop
        ESC
    end

    it "allows scripts without stop in GUI mode" do
      s = parse(<<-ESC, headless: false)
        machine 48k
        @F100 dump-screen out.png
        ESC
      s.has_unconditional_stop?.should be_false
    end
  end

  describe "press" do
    it "parses single-key press with default hold" do
      s = parse <<-ESC
        machine 48k
        @F100 press SPACE
        @F200 stop
        ESC
      ev = s.events[0]
      ev.kind.should eq(Escript::Event::Kind::Press)
      ev.keys.not_nil!.should eq(["SPACE"])
      ev.hold_tstates.not_nil!.should eq(69_888_i64 * 5)
    end

    it "parses compound key" do
      s = parse <<-ESC
        machine 48k
        @F100 press SYMBOL+P
        @F200 stop
        ESC
      s.events[0].keys.not_nil!.should eq(["SYMBOL", "P"])
    end

    it "parses hold in frames" do
      s = parse <<-ESC
        machine 48k
        @F100 press A hold=10f
        @F200 stop
        ESC
      s.events[0].hold_tstates.not_nil!.should eq(69_888_i64 * 10)
    end

    it "parses hold in tstates" do
      s = parse <<-ESC
        machine 48k
        @F100 press A hold=14336t
        @F200 stop
        ESC
      s.events[0].hold_tstates.not_nil!.should eq(14336_i64)
    end

    it "rejects unknown keys" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 press FOO
        @F200 stop
        ESC
    end

    it "rejects compound key with empty parts" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 press A++B
        @F200 stop
        ESC
    end

    it "rejects hold without unit suffix" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 press A hold=5
        @F200 stop
        ESC
    end
  end

  describe "stop-at-pc" do
    it "parses single addr" do
      s = parse <<-ESC
        machine 48k
        stop-at-pc 0x1234
        @F100 stop
        ESC
      s.stop_at_pcs.should eq([0x1234_u16])
    end

    it "parses comma-separated addrs" do
      s = parse <<-ESC
        machine 48k
        stop-at-pc 0x1234,0x5678
        @F100 stop
        ESC
      s.stop_at_pcs.should eq([0x1234_u16, 0x5678_u16])
    end

    it "parses save-snapshot= for .z80, .sna and .szx, whatever the case of the extension" do
      ["bp.z80", "bp.sna", "bp.szx", "dir/bp.SZX"].each do |path|
        s = parse <<-ESC
          machine 48k
          stop-at-pc 0x1234 save-snapshot=#{path}
          @F100 stop
          ESC
        s.stop_at_pc_save_snapshot.should eq(path)
      end
    end

    it "has no snapshot to save without save-snapshot=" do
      s = parse <<-ESC
        machine 48k
        stop-at-pc 0x1234
        @F100 stop
        ESC
      s.stop_at_pc_save_snapshot.should be_nil
    end

    it "rejects a second save-snapshot=" do
      expect_parse_error <<-ESC
        machine 48k
        stop-at-pc 0x1234 save-snapshot=a.z80
        stop-at-pc 0x5678 save-snapshot=b.szx
        @F100 stop
        ESC
    end

    it "rejects a save-snapshot= path that is not .z80, .sna or .szx" do
      ["bp", "bp.json", "bp.tap", "bp.z80x", "bp.z80.txt"].each do |path|
        expect_parse_error <<-ESC
          machine 48k
          stop-at-pc 0x1234 save-snapshot=#{path}
          @F100 stop
          ESC
      end
    end

    it "no longer takes save-z80= on stop-at-pc" do
      expect_parse_error <<-ESC
        machine 48k
        stop-at-pc 0x1234 save-z80=bp.z80
        @F100 stop
        ESC
    end

    it "rejects unknown named arg" do
      expect_parse_error <<-ESC
        machine 48k
        stop-at-pc 0x1234 foo=bar
        @F100 stop
        ESC
    end

    it "rejects out-of-range addr" do
      expect_parse_error <<-ESC
        machine 48k
        stop-at-pc 0x10000
        @F100 stop
        ESC
    end
  end

  describe "dump-mem" do
    it "parses addr:len path" do
      s = parse <<-ESC
        machine 48k
        @F100 dump-mem 0x4000:0x1B00 screen.bin
        @F200 stop
        ESC
      ev = s.events[0]
      ev.addr.not_nil!.should eq(0x4000_u16)
      ev.length.not_nil!.should eq(0x1B00)
      ev.path.not_nil!.should eq("screen.bin")
    end

    it "rejects len=0" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 dump-mem 0x4000:0 x.bin
        @F200 stop
        ESC
    end
  end

  describe "dump-screen" do
    it "parses path with default scale and no border" do
      s = parse <<-ESC
        machine 48k
        @F100 dump-screen out.png
        @F200 stop
        ESC
      ev = s.events[0]
      ev.path.not_nil!.should eq("out.png")
      ev.scale.should be_nil
      ev.border_mode.should eq(Config::BorderMode::None)
    end

    it "parses scale and border flag" do
      s = parse <<-ESC
        machine 48k
        @F100 dump-screen out.png scale=2 border
        @F200 stop
        ESC
      ev = s.events[0]
      ev.scale.not_nil!.should eq(2)
      ev.border_mode.should eq(Config::BorderMode::Full)
    end

    it "parses half-border flag" do
      s = parse <<-ESC
        machine 48k
        @F100 dump-screen out.png half-border
        @F200 stop
        ESC
      ev = s.events[0]
      ev.border_mode.should eq(Config::BorderMode::Half)
    end

    it "rejects combining border and half-border" do
      expect_parse_error <<-ESC
        machine 48k
        @F100 dump-screen out.png border half-border
        @F200 stop
        ESC
    end
  end

  describe "comments and quoting" do
    it "ignores end-of-line comments" do
      s = parse <<-ESC
        machine 48k    # this is the model
        @F100 stop     # done
        ESC
      s.machine.should eq("48k")
    end

    it "supports quoted positional with spaces" do
      s = parse <<-ESC
        machine 48k
        tape "my game.tap"
        @F100 stop
        ESC
      s.tape_path.should eq("my game.tap")
    end

    it "rejects unterminated quoted string" do
      expect_parse_error <<-ESC
        machine 48k
        tape "broken
        @F100 stop
        ESC
    end
  end

  describe "snapshot/tape/floppy/betadisk directives" do
    it "parses snapshot with a .z80 path" do
      s = parse <<-ESC
        machine 48k
        snapshot game.z80
        @F1 stop
        ESC
      s.snapshot_path.should eq("game.z80")
    end

    it "rejects non-snapshot extension for snapshot" do
      expect_parse_error <<-ESC
        machine 48k
        snapshot game.tap
        @F1 stop
        ESC
    end

    it "rejects non-tape extension for tape" do
      expect_parse_error <<-ESC
        machine 48k
        tape game.z80
        @F1 stop
        ESC
    end

    it "accepts floppy on +3" do
      s = parse <<-ESC
        machine +3
        floppy game.dsk
        @F1 stop
        ESC
      s.floppy_path.should eq("game.dsk")
    end

    it "rejects floppy on non-+3 machines" do
      expect_parse_error <<-ESC
        machine 128k
        floppy game.dsk
        @F1 stop
        ESC
    end

    it "accepts betadisk on pentagon" do
      s = parse <<-ESC
        machine pentagon
        betadisk game.trd
        @F1 stop
        ESC
      s.betadisk_path.should eq("game.trd")
    end

    it "accepts a .zxp snapshot on zxpoly, with the 128K frame length" do
      s = parse <<-ESC
        machine zxpoly
        snapshot game.zxp
        @F2 stop
        ESC
      s.snapshot_path.should eq("game.zxp")
      s.events.last.tstates.should eq(2 * 70908)
    end

    it "accepts betadisk on zxpoly" do
      s = parse <<-ESC
        machine zxpoly
        betadisk game.trd
        @F1 stop
        ESC
      s.betadisk_path.should eq("game.trd")
    end

    it "rejects betadisk on non-pentagon machines" do
      expect_parse_error <<-ESC
        machine 48k
        betadisk game.trd
        @F1 stop
        ESC
    end

    it "rejects floppy when machine is unset" do
      expect_parse_error <<-ESC
        floppy game.dsk
        machine +3
        @F1 stop
        ESC
    end
  end

  describe "trace-tape" do
    it "parses with named outputs" do
      s = parse <<-ESC
        machine 48k
        trace-tape ear-out=ear.tsv pc-out=pc.tsv
        @F100 stop
        ESC
      s.trace_tape?.should be_true
      s.trace_tape_ear_out.should eq("ear.tsv")
      s.trace_tape_pc_out.should eq("pc.tsv")
    end
  end
end
