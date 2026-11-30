require "spec"
require "../../src/tunes"
require "./support/builders"

ZX_FRAME_CHIP  = 35_469 # 70938 T-states of a frame, at half the Z80 clock
CPC_FRAME_CHIP = 20_000 # 80000 T-states of a frame, at a quarter of the Z80 clock

private def ret : Array(UInt8)
  [0xC9_u8]
end

private def info(song : Tunes::Song, label : String) : Tunes::InfoItem?
  song.info.find { |item| item.label == label }
end

private def writes_of(song : Tunes::Song) : Array({Int64, UInt8, UInt8})
  song.writes.map { |write| {write.time, write.reg, write.value} }
end

# A song whose code is *init* at 0x8000 followed by *routine*, which is the
# interrupt routine when *with_interrupt* is true.
private def tune(init : Array(UInt8), routine : Array(UInt8) = ret, length : Int32 = 5, with_interrupt : Bool = true,
                 name : String = "", fade : Int32 = 0, high : Int32 = 0, low : Int32 = 0,
                 stack : Int32 = 0xFFFF) : TunesSpec::AYSong
  code = init + routine
  routine_at = 0x8000 + init.size
  TunesSpec::AYSong.new(name: name, length: length, fade: fade, high: high, low: low, stack: stack, init: 0x8000,
    interrupt: with_interrupt ? routine_at : 0, blocks: [{0x8000, Bytes.new(code.size) { |i| code[i] }}])
end

describe Tunes::Formats::AY do
  describe "watching a run" do
    it "is told the fraction done once per frame, rising, and can see the song through" do
      fractions = [] of Float64
      watch = ->(fraction : Float64) do
        fractions << fraction
        true
      end
      bytes = TunesSpec.ay([tune(ret, TunesSpec.zx_ay_write(0, 1) + ret, length: 6)])
      song = Tunes::Formats::AY.parse(bytes, nil, watch)
      song.writes.size.should eq(5)
      fractions.size.should eq(6) # once at the end of each frame, the last at the end of the song
      fractions.each_cons(2) { |pair| pair[1].should be > pair[0] }
      fractions.first.should be_close(1.0 / 6, 1e-9)
      fractions.last.should be_close(1.0, 1e-9)
    end

    it "stops with Tunes::Cancelled when the watch says so" do
      calls = 0
      watch = ->(_fraction : Float64) do
        calls += 1
        calls < 3
      end
      bytes = TunesSpec.ay([tune(ret, TunesSpec.zx_ay_write(0, 1) + ret, length: 100)])
      expect_raises(Tunes::Cancelled) { Tunes::Formats::AY.parse(bytes, nil, watch) }
      calls.should eq(3) # and it did not go on to run the other 97 frames
    end

    it "is reached through the loader" do
      calls = 0
      watch = ->(_fraction : Float64) do
        calls += 1
        true
      end
      bytes = TunesSpec.ay([tune(ret, TunesSpec.zx_ay_write(0, 1) + ret, length: 6)])
      Tunes::Loader.parse(bytes, "song.ay", nil, watch)
      calls.should eq(6)
    end
  end

  describe "the interrupt routine" do
    it "runs once per frame, each time at the same point of the frame" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret, TunesSpec.zx_ay_write(0, 0x55) + ret, length: 6)]))
      times = song.writes.map(&.time)
      times.size.should eq(5) # the first interrupt comes at the end of the first frame
      times.first.should be >= ZX_FRAME_CHIP
      times.first.should be < ZX_FRAME_CHIP + 200
      times.each_cons(2) { |pair| (pair[1] - pair[0]).should eq(ZX_FRAME_CHIP) }
      song.writes.each { |write| {write.reg, write.value}.should eq({0_u8, 0x55_u8}) }
      song.length_clocks.should eq(6_i64 * ZX_FRAME_CHIP)
    end

    it "is called through the vector at I * 256 + 0xFF when the file has no interrupt routine (IM 2)" do
      # INIT puts the handler address at 0x03FF, where I = 3 and the data bus 0xFF point to.
      handler = 0x8000 + 8
      init = [0x21_u8, (handler & 0xFF).to_u8, (handler >> 8).to_u8, 0x22_u8, 0xFF_u8, 0x03_u8, 0xC9_u8, 0x00_u8]
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(init, TunesSpec.zx_ay_write(0, 0x66) + [0xFB_u8, 0xC9_u8],
        with_interrupt: false)]))
      song.writes.size.should eq(4)
      song.writes.first.value.should eq(0x66_u8)
    end

    it "does not run while interrupts are disabled" do
      # DI and an infinite loop: INIT never returns, so the interrupt routine is never called.
      spin = [0xF3_u8, 0x18_u8, 0xFE_u8]
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(spin, TunesSpec.zx_ay_write(0, 1) + ret)]))
      song.writes.should be_empty
    end
  end

  describe "chip time" do
    it "is the T-state of the write halved: a write at T-state 74 is at chip clock 37" do
      # DI, CALL, LD BC, LD A, OUT, LD B, LD A, OUT: the last OUT writes at T-state 74.
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(TunesSpec.zx_ay_write(0, 0x42) + ret, length: 2)]))
      writes_of(song).should eq([{37_i64, 0_u8, 0x42_u8}])
    end

    it "rounds to the nearest chip clock: T-state 81 is chip clock 41" do
      lead = [0x3E_u8, 0x00_u8] # LD A,0 takes 7 T-states
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(lead + TunesSpec.zx_ay_write(0, 0x42) + ret, length: 2)]))
      writes_of(song).should eq([{41_i64, 0_u8, 0x42_u8}])
    end

    it "does not record writes to registers 14 and 15, the I/O ports" do
      init = TunesSpec.zx_ay_write(14, 1) + TunesSpec.zx_ay_write(15, 2) + TunesSpec.zx_ay_write(1, 3) + ret
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(init, length: 2)]))
      writes_of(song).map { |_, reg, _| reg }.should eq([1_u8])
    end
  end

  describe "the start-up of the player" do
    it "starts INIT with HiReg in A, LoReg in C, I = 3 and SP = the stack" do
      high = 0xAB
      low = 0xCD
      read_back = [0x32_u8, 0x00_u8, 0x90_u8,                   # LD (9000h),A            A = HiReg
                   0x79_u8, 0x32_u8, 0x01_u8, 0x90_u8,          # LD A,C ; LD (9001h),A   C = LoReg
                   0xED_u8, 0x57_u8, 0x32_u8, 0x02_u8, 0x90_u8, # LD A,I ; LD (9002h),A   I = 3
                   0xED_u8, 0x73_u8, 0x03_u8, 0x90_u8]          # LD (9003h),SP
      out_of = ->(address : Int32, reg : Int32) do
        [0x3A_u8, (address & 0xFF).to_u8, (address >> 8).to_u8] + TunesSpec.zx_ay_write_a(reg)
      end
      init = read_back + out_of.call(0x9000, 0) + out_of.call(0x9001, 1) + out_of.call(0x9002, 2) +
             out_of.call(0x9003, 3) + out_of.call(0x9004, 4) + ret
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(init, high: high, low: low, stack: 0x7FF0)]))
      # SP is the stack minus 2: the CALL of INIT pushed its return address.
      values = writes_of(song).map { |_, reg, value| {reg, value} }
      values.should eq([{0_u8, 0xAB_u8}, {1_u8, 0xCD_u8}, {2_u8, 3_u8}, {3_u8, 0xEE_u8}, {4_u8, 0x7F_u8}])
    end

    it "fills the memory: RET up to 0xFF, 0xFF up to 0x3FFF, 0 above, EI at 0x38" do
      probes = [0x0050, 0x0100, 0x3FFF, 0x4000, 0x0038, 0xFFFF]
      init = Array(UInt8).new
      probes.each_with_index do |address, reg|
        init += [0x3A_u8, (address & 0xFF).to_u8, (address >> 8).to_u8] + TunesSpec.zx_ay_write_a(reg)
      end
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(init + ret)]))
      writes_of(song).map { |_, _, value| value }.should eq([0xC9_u8, 0xFF_u8, 0xFF_u8, 0x00_u8, 0xFB_u8, 0x00_u8])
    end

    it "calls the first block's address when INIT is 0" do
      code = TunesSpec.zx_ay_write(0, 0x42) + ret
      block = {0x9000, Bytes.new(code.size) { |i| code[i] }}
      data = TunesSpec.ay([TunesSpec::AYSong.new(length: 3, init: 0, blocks: [block])])
      # No interrupt routine and no vector: each interrupt restarts the player, which calls INIT again.
      writes = writes_of(Tunes::Formats::AY.parse(data))
      writes.map { |_, reg, value| {reg, value} }.uniq!.should eq([{0_u8, 0x42_u8}])
      writes.size.should eq(3)
    end
  end

  describe "blocks" do
    it "loads a block shorter than its record says, up to the end of the file" do
      # The record says 200 bytes; the file holds 20 (INIT and a marker byte), so the byte after is still 0.
      body = TunesSpec.zx_ay_write(0, 1) + ret
      after = 0x8000 + 3 + 12 + body.size                         # the probe and its write come first
      probe = [0x3A_u8, (after & 0xFF).to_u8, (after >> 8).to_u8] # LD A,(that byte)
      init = probe + TunesSpec.zx_ay_write_a(1) + body
      song = TunesSpec::AYSong.new(length: 3, init: 0x8000, blocks: [{0x8000, Bytes.new(init.size) { |i| init[i] }}],
        declared_lengths: [200] of Int32?)
      data = TunesSpec.ay([song])
      writes = Tunes::Formats::AY.parse(data).writes
      writes.find! { |write| write.reg == 1 }.value.should eq(0_u8)
    end

    it "skips a block whose data lies outside the file and plays the others" do
      code = TunesSpec.zx_ay_write(0, 0x31) + ret
      song = TunesSpec::AYSong.new(length: 3, init: 0x8000,
        blocks: [{0x9000, Bytes[1, 2, 3]}, {0x8000, Bytes.new(code.size) { |i| code[i] }}],
        outside: [true, false])
      parsed = Tunes::Formats::AY.parse(TunesSpec.ay([song]))
      parsed.writes.first.value.should eq(0x31_u8)
      info(parsed, "Data blocks").not_nil!.value.should eq("1")
    end
  end

  describe "machine, clock and length" do
    it "recognises a ZX Spectrum from the AY port and assumes its clocks" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(TunesSpec.zx_ay_write(0, 1) + ret)]))
      song.chip_clock_hz.should eq(1_773_450)
      info(song, "Machine").not_nil!.value.should eq("ZX Spectrum")
      info(song, "Z80 clock").not_nil!.value.should eq("3546900 Hz")
      info(song, "Chip clock").not_nil!.value.should eq("1773450 Hz")
      info(song, "Machine").not_nil!.assumed.should be_true
      info(song, "Interrupt rate").not_nil!.value.should eq("50 Hz")
    end

    it "recognises an Amstrad CPC from its ports: 4 MHz Z80, 1 MHz AY, 80000 T-states per frame" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret, TunesSpec.cpc_ay_write(3, 0x77) + ret, length: 4)]))
      song.chip_clock_hz.should eq(1_000_000)
      writes_of(song).map { |_, reg, value| {reg, value} }.should eq([{3_u8, 0x77_u8}] * 3)
      song.writes.map(&.time).each_cons(2) { |pair| (pair[1] - pair[0]).should eq(CPC_FRAME_CHIP) }
      song.length_clocks.should eq(4_i64 * CPC_FRAME_CHIP)
      info(song, "Machine").not_nil!.value.should eq("Amstrad CPC")
    end

    it "does not take a ZX write to port 0xFE for a CPC and counts the beeper changes" do
      beeper = [0x3E_u8, 0x10_u8, 0xD3_u8, 0xFE_u8, 0xAF_u8, 0xD3_u8, 0xFE_u8, 0xC9_u8]
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(beeper)]))
      info(song, "Machine").not_nil!.value.should eq("ZX Spectrum")
      info(song, "Beeper").not_nil!.value.should contain("2 changes")
      song.writes.should be_empty
    end

    it "records each change of the beeper at the T-state of its OUT, in chip clocks" do
      # DI 0-4, CALL 4-21, LD A,n 21-28, OUT (n),A 28-39 writes at T-state 37 (the third of its
      # I/O cycle), XOR A 39-43, OUT (n),A 43-54 writes at 52. Half of 37 and 52, rounded: 19, 26.
      # Writing the same level again is no change.
      code = [0x3E_u8, 0x10_u8, 0xD3_u8, 0xFE_u8, 0xAF_u8, 0xD3_u8, 0xFE_u8, 0xD3_u8, 0xFE_u8, 0xC9_u8]
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(code)]))
      song.beeper.should eq([{19_i64, true}, {26_i64, false}])
    end

    it "says no AY port was used when none was" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret)]))
      info(song, "Machine").not_nil!.value.should contain("no AY port")
      info(song, "Z80 clock").should be_nil
    end

    it "takes the length from the file, in frames of 1/50 s" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(TunesSpec.zx_ay_write(0, 1) + ret, length: 150)]))
      song.length_clocks.should eq(150_i64 * ZX_FRAME_CHIP)
      info(song, "Song length").not_nil!.value.should eq("3.00 s")
      info(song, "Song length").not_nil!.assumed.should be_false
    end

    it "cuts a song of unknown length (0) after 3 minutes and says the length is assumed" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(TunesSpec.zx_ay_write(0, 1) + ret, length: 0)]))
      song.length_clocks.should eq(9000_i64 * ZX_FRAME_CHIP)
      info(song, "Song length").not_nil!.value.should eq("180.00 s")
      info(song, "Song length").not_nil!.assumed.should be_true
    end

    it "shows the fade as not played" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret, fade: 100)]))
      info(song, "Fade").not_nil!.value.should contain("not played")
    end
  end

  describe "songs and texts" do
    it "plays the first song the file names, or the one asked for" do
      first = tune(ret, TunesSpec.zx_ay_write(0, 0x11) + ret, name: "One")
      second = tune(ret, TunesSpec.zx_ay_write(0, 0x22) + ret, name: "Two")
      data = TunesSpec.ay([first, second], first_song: 1)
      writes_of(Tunes::Formats::AY.parse(data)).first[2].should eq(0x22_u8)
      song = Tunes::Formats::AY.parse(data, 0)
      writes_of(song).first[2].should eq(0x11_u8)
      info(song, "Song").not_nil!.value.should eq("1 of 2")
      info(song, "Song name").not_nil!.value.should eq("One")
      Tunes::Formats::AY.song_count(data).should eq(2)
    end

    it "refuses a song that does not exist" do
      data = TunesSpec.ay([tune(ret)])
      expect_raises(Tunes::FormatError, /song 3 does not exist/) { Tunes::Formats::AY.parse(data, 2) }
      expect_raises(Tunes::FormatError, /song 0 does not exist/) { Tunes::Formats::AY.parse(data, -1) }
    end

    it "shows the author, the comment, the versions and the addresses" do
      data = TunesSpec.ay([tune(ret, stack: 0x7FF0, high: 1, low: 2)], author: "An Author", misc: "(c) Someone",
        file_version: 4, player_version: 3)
      song = Tunes::Formats::AY.parse(data)
      info(song, "Format").not_nil!.value.should eq("AY (ZXAYEMUL)")
      info(song, "Author").not_nil!.value.should eq("An Author")
      info(song, "Comment").not_nil!.value.should eq("(c) Someone")
      info(song, "File version").not_nil!.value.should eq("4")
      info(song, "Player version").not_nil!.value.should eq("3")
      info(song, "Stack, init, interrupt").not_nil!.value.should eq("0x7ff0, 0x8000, 0x8001")
      info(song, "Data blocks").not_nil!.value.should eq("1")
    end

    it "leaves out empty texts" do
      song = Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret)]))
      {"Author", "Comment", "Song name"}.each { |label| info(song, label).should be_nil }
    end
  end

  describe "errors" do
    it "rejects a file without ZXAY" do
      expect_raises(Tunes::FormatError, /ZXAY/) { Tunes::Formats::AY.parse(Bytes.new(40)) }
    end

    it "refuses the other types, naming the type" do
      data = TunesSpec.ay([tune(ret)], type: "AMAD")
      expect_raises(Tunes::FormatError, /AMAD/) { Tunes::Formats::AY.parse(data) }
    end

    it "rejects a header that is cut short" do
      expect_raises(Tunes::FormatError, /cut short/) { Tunes::Formats::AY.parse(TunesSpec.ay([tune(ret)])[0, 12]) }
    end

    it "rejects pointers that lead outside the file" do
      data = TunesSpec.ay([tune(ret)])
      broken = data.dup
      broken[18] = 0x7F_u8 # the pointer to the song structures
      broken[19] = 0x00_u8
      expect_raises(Tunes::FormatError) { Tunes::Formats::AY.parse(broken) }
    end

    it "rejects text that is not zero-terminated" do
      data = TunesSpec.ay([tune(ret)], author: "Author")
      cut = data[0, data.index!(0_u8, 20)]
      expect_raises(Tunes::FormatError) { Tunes::Formats::AY.parse(cut) }
    end
  end

  describe "identifier?" do
    it "recognises ZXAY, the start of every type" do
      Tunes::Formats::AY.identifier?("ZXAYEMUL....".to_slice).should be_true
      Tunes::Formats::AY.identifier?("ZXAYAMAD....".to_slice).should be_true
      Tunes::Formats::AY.identifier?("ZXA".to_slice).should be_false
      Tunes::Formats::AY.identifier?("PSG\x1A....".to_slice).should be_false
    end
  end
end
