# .ay (ZXAYEMUL): Z80 code and data that is run, and the writes it makes to the
# AY chip are recorded. Layout, start-up and unknown parts:
# documentation/file_formats/ay_music/ay.md.
#
# Only the EMUL type is played. The format does not say how fast the Z80 runs,
# so the values of the reference players are used and shown as assumed.
module Tunes::Formats::AY
  # The first four bytes of every AY file; the next four are the type.
  MAGIC = "ZXAY"

  # A ZX Spectrum 128, which is what most AY files were made for.
  ZX_CLOCK_HZ    = 3_546_900
  ZX_AY_CLOCK_HZ = ZX_CLOCK_HZ // 2
  ZX_FRAME       = ZX_CLOCK_HZ // 50

  # An Amstrad CPC: the Z80 runs at 4 MHz and the AY at 1 MHz.
  CPC_CLOCK_HZ    = 4_000_000
  CPC_AY_CLOCK_HZ = 1_000_000
  CPC_FRAME       = CPC_CLOCK_HZ // 50

  # How long the /INT line of the ULA stays active, in T-states.
  INTERRUPT_PULSE = 32

  # The format allows a length of 0 for "unknown". The music is cut after 3 minutes.
  UNKNOWN_LENGTH_FRAMES = 3 * 60 * 50

  # What is read about one song of the file.
  private record SongData, name : String, length_frames : Int32, fade_frames : Int32, high : UInt8, low : UInt8,
    stack : UInt16, init : UInt16, interrupt : UInt16, blocks : Array({UInt16, Bytes})

  private record Header, file_version : UInt8, player_version : UInt8, author : String, misc : String,
    songs : Int32, first_song : Int32, songs_at : Int32

  # The result of running the Z80: AY writes and beeper changes in T-states, and what happened.
  private record Run, writes : Array({Int64, UInt8, UInt8}), cpc : Bool?, beeper : Array({Int64, Bool})

  # Number of songs in the file.
  def self.song_count(data : Bytes) : Int32
    read_header(data).songs
  end

  # Whether the data starts with `ZXAY`.
  def self.identifier?(data : Bytes) : Bool
    data.size >= 4 && data[0, 4] == MAGIC.to_slice
  end

  # *song* is the number of the song to play, from 0; by default the first song
  # the file names.
  # *watch* is told the fraction of the run done once per frame, and can stop it.
  def self.parse(data : Bytes, song : Int32? = nil, watch : Tunes::Watch? = nil) : Tunes::Song
    header = read_header(data)
    index = song || header.first_song
    unless 0 <= index < header.songs
      raise Tunes::FormatError.new("song #{index + 1} does not exist: the file has #{header.songs}")
    end
    tune = read_song(data, header, index)
    frames = tune.length_frames == 0 ? UNKNOWN_LENGTH_FRAMES : tune.length_frames
    # The first run assumes a ZX Spectrum. A CPC is found by the first port it uses, perhaps in the
    # interrupt routine; it is then run again with the frames of a CPC from the start.
    run = run_z80(tune, frames, false, watch)
    run = run_z80(tune, frames, true, watch) if run.cpc == true
    cpc = run.cpc == true
    chip_clock = cpc ? CPC_AY_CLOCK_HZ : ZX_AY_CLOCK_HZ
    ratio = (cpc ? CPC_CLOCK_HZ : ZX_CLOCK_HZ) // chip_clock
    frame = cpc ? CPC_FRAME : ZX_FRAME
    writes = run.writes.map { |time, reg, value| Tunes::Write.new((time + ratio // 2) // ratio, 0_u8, reg, value) }
    beeper = run.beeper.map { |time, high| {(time + ratio // 2) // ratio, high} }
    length = frames.to_i64 * frame // ratio
    Tunes::Song.new(writes, chip_clock, 1, length, info_items(header, tune, index, run, frames), beeper: beeper)
  end

  private def self.read_header(data : Bytes) : Header
    raise Tunes::FormatError.new("not an AY file: missing ZXAY") unless identifier?(data)
    raise Tunes::FormatError.new("AY header is cut short") if data.size < 20
    type = String.new(data[4, 4], "ISO-8859-1")
    raise Tunes::FormatError.new("AY file type #{type} is not supported (only EMUL)") unless type == "EMUL"
    Header.new(data[8], data[9], string_at(data, pointer(data, 12)), string_at(data, pointer(data, 14)),
      data[16].to_i32 + 1, data[17].to_i32, pointer(data, 18))
  end

  # A relative pointer: a signed 16-bit value, counted from its own position.
  private def self.pointer(data : Bytes, at : Int32) : Int32
    return -1 unless at + 2 <= data.size
    target = at + (be16(data, at).to_i16!).to_i32
    0 <= target < data.size ? target : -1
  end

  private def self.string_at(data : Bytes, at : Int32) : String
    return "" if at < 0
    stop = data.index(0_u8, at) || raise Tunes::FormatError.new("AY text is not zero-terminated")
    String.new(data[at, stop - at], "ISO-8859-1")
  end

  private def self.be16(data : Bytes, at : Int32) : UInt16
    (data[at].to_u16 << 8) | data[at + 1]
  end

  private def self.read_song(data : Bytes, header : Header, index : Int32) : SongData
    structure = header.songs_at + 4 * index
    if header.songs_at < 0 || structure + 4 > data.size
      raise Tunes::FormatError.new("AY song structure is outside the file")
    end
    name = string_at(data, pointer(data, structure))
    at = pointer(data, structure + 2)
    raise Tunes::FormatError.new("AY song data is outside the file") if at < 0 || at + 14 > data.size
    points = pointer(data, at + 10)
    raise Tunes::FormatError.new("AY points are outside the file") if points < 0 || points + 6 > data.size
    SongData.new(name, be16(data, at + 4).to_i32, be16(data, at + 6).to_i32, data[at + 8], data[at + 9],
      be16(data, points), be16(data, points + 2), be16(data, points + 4), read_blocks(data, pointer(data, at + 12)))
  end

  # Records of an address, a length and a relative offset to the data, until an
  # address of 0. A length is cut to the 64 KiB of memory and to the end of the
  # file; a block whose data starts outside the file is skipped.
  private def self.read_blocks(data : Bytes, at : Int32) : Array({UInt16, Bytes})
    raise Tunes::FormatError.new("AY blocks are outside the file") if at < 0
    blocks = Array({UInt16, Bytes}).new
    while at + 2 <= data.size && be16(data, at) != 0
      raise Tunes::FormatError.new("AY block list is cut short") if at + 6 > data.size
      address = be16(data, at)
      start = at + 4 + be16(data, at + 4).to_i16!.to_i32
      if 0 <= start < data.size
        length = {be16(data, at + 2).to_i32, 0x10000 - address, data.size - start}.min
        blocks << {address, data[start, length]}
      end
      at += 6
    end
    blocks
  end

  # The memory of the player of version 3: RET in the first 256 bytes, 0xFF up
  # to 0x3FFF, 0 above, and EI at the interrupt address of mode 1.
  private def self.build_memory(tune : SongData) : Z80::FlatMemory
    memory = Z80::FlatMemory.new
    0x0100.times { |i| memory.write(i.to_u16, 0xC9_u8) }
    (0x0100...0x4000).each { |i| memory.write(i.to_u16, 0xFF_u8) }
    memory.write(0x0038_u16, 0xFB_u8)
    init = tune.init != 0 ? tune.init : (tune.blocks.first?.try(&.[0]) || 0_u16)
    start_code(init, tune.interrupt).each_with_index { |byte, i| memory.write(i.to_u16, byte) }
    tune.blocks.each do |address, bytes|
      bytes.each_with_index { |byte, i| memory.write(address &+ i, byte) }
    end
    memory
  end

  # DI, CALL init, then a loop of IM 2 (or IM 1), EI, HALT, and for IM 1 a
  # CALL of the interrupt routine.
  private def self.start_code(init : UInt16, interrupt : UInt16) : Array(UInt8)
    call = [0xCD_u8, (init & 0xFF).to_u8, (init >> 8).to_u8]
    if interrupt == 0
      [0xF3_u8] + call + [0xED_u8, 0x5E_u8, 0xFB_u8, 0x76_u8, 0x18_u8, 0xFA_u8]
    else
      routine = [0xCD_u8, (interrupt & 0xFF).to_u8, (interrupt >> 8).to_u8]
      [0xF3_u8] + call + [0xED_u8, 0x56_u8, 0xFB_u8, 0x76_u8] + routine + [0x18_u8, 0xF7_u8]
    end
  end

  private def self.run_z80(tune : SongData, frames : Int32, cpc : Bool, watch : Tunes::Watch?) : Run
    ports = Ports.new
    cpu = Z80::CPU.new(memory: build_memory(tune), io: ports)
    ports.cpu = cpu
    pair = (tune.high.to_u16 << 8) | tune.low
    cpu.af = pair
    cpu.bc = pair
    cpu.de = pair
    cpu.hl = pair
    cpu.af_shadow = pair
    cpu.b_shadow = cpu.d_shadow = cpu.h_shadow = tune.high
    cpu.c_shadow = cpu.e_shadow = cpu.l_shadow = tune.low
    cpu.ix = pair
    cpu.iy = pair
    cpu.i = 3_u8
    cpu.sp = tune.stack
    cpu.pc = 0_u16
    cpu.im = 0_u8
    drive(cpu, ports, frames, (cpc ? CPC_FRAME : ZX_FRAME).to_i64, watch)
    Run.new(ports.writes, ports.cpc, ports.beeper)
  end

  # Runs the Z80 for *frames* frames, raising the interrupt at the end of each.
  # A halted CPU waits for the next interrupt, so time jumps to it.
  private def self.drive(cpu : Z80::CPU, ports : Ports, frames : Int32, frame : Int64, watch : Tunes::Watch?) : Nil
    next_interrupt = frame
    total = frames.to_i64 * frame
    while cpu.tstates < total
      cpu.tstates = {cpu.tstates, next_interrupt}.max if cpu.halted?
      if cpu.tstates >= next_interrupt
        raise Tunes::Cancelled.new if watch && !watch.call(next_interrupt.to_f64 / total)
        cpu.assert_int(INTERRUPT_PULSE)
        next_interrupt += frame
      else
        cpu.step
      end
    end
  end

  # The ports of the machine. Reads give 0xFF. The first AY port used tells a
  # ZX Spectrum from an Amstrad CPC.
  private class Ports < Z80::IOBus
    getter writes = Array({Int64, UInt8, UInt8}).new
    getter cpc : Bool? = nil
    # Changes of port 0xFE bit 4: the T-state and whether it goes high. It starts low.
    getter beeper = Array({Int64, Bool}).new
    property! cpu : Z80::CPU
    @selected = 0_u8
    @latch = 0_u8

    def read(port : UInt16) : UInt8
      0xFF_u8
    end

    def write(port : UInt16, value : UInt8) : Nil
      high = (port >> 8).to_u8
      if (port & 0xFF) == 0xFD && @cpc != true
        zx_ay(high, value)
      elsif (port & 0xFF) == 0xFE && @cpc != true
        @cpc = false
        beeper_port(value)
      elsif high == 0xF4 && @cpc != false
        @cpc = true
        @latch = value
      elsif high == 0xF6 && @cpc != false
        @cpc = true
        cpc_ay(value)
      end
    end

    private def zx_ay(high : UInt8, value : UInt8) : Nil
      case high & 0xC0
      when 0xC0
        @cpc = false
        @selected = value & 0x0F
      when 0x80
        @cpc = false
        record(value)
      end
    end

    private def cpc_ay(value : UInt8) : Nil
      case value & 0xC0
      when 0xC0 then @selected = @latch & 0x0F
      when 0x80 then record(@latch)
      end
    end

    private def record(value : UInt8) : Nil
      return if @selected > 13
      @writes << {cpu.tstates, @selected, value}
    end

    private def beeper_port(value : UInt8) : Nil
      high = value & 0x10 != 0
      @beeper << {cpu.tstates, high} unless high == (@beeper.last?.try(&.[1]) || false)
    end
  end

  private def self.info_items(header : Header, tune : SongData, index : Int32, run : Run,
                              frames : Int32) : Array(Tunes::InfoItem)
    items = [Tunes::InfoItem.new("Format", "AY (ZXAYEMUL)"),
             Tunes::InfoItem.new("File version", header.file_version.to_s),
             Tunes::InfoItem.new("Player version", header.player_version.to_s)]
    items << Tunes::InfoItem.new("Author", header.author) unless header.author.empty?
    items << Tunes::InfoItem.new("Comment", header.misc) unless header.misc.empty?
    items << Tunes::InfoItem.new("Song", "#{index + 1} of #{header.songs}")
    items << Tunes::InfoItem.new("Song name", tune.name) unless tune.name.empty?
    items.concat(length_items(tune, frames))
    items.concat(machine_items(run))
    addresses = "0x#{hex(tune.stack)}, 0x#{hex(tune.init)}, 0x#{hex(tune.interrupt)}"
    items << Tunes::InfoItem.new("Stack, init, interrupt", addresses)
    items << Tunes::InfoItem.new("Data blocks", tune.blocks.size.to_s)
    items
  end

  private def self.length_items(tune : SongData, frames : Int32) : Array(Tunes::InfoItem)
    seconds = "#{frames // 50}.#{(frames % 50 * 2).to_s.rjust(2, '0')} s"
    items = [Tunes::InfoItem.new("Song length", seconds, tune.length_frames == 0)]
    items << Tunes::InfoItem.new("Fade", "#{tune.fade_frames} frames (not played)") unless tune.fade_frames == 0
    items
  end

  private def self.machine_items(run : Run) : Array(Tunes::InfoItem)
    machine = run.cpc.nil? ? "no AY port was used" : (run.cpc ? "Amstrad CPC" : "ZX Spectrum")
    items = [Tunes::InfoItem.new("Machine", machine, true)]
    unless run.cpc.nil?
      items << Tunes::InfoItem.new("Z80 clock", "#{run.cpc ? CPC_CLOCK_HZ : ZX_CLOCK_HZ} Hz", true)
      items << Tunes::InfoItem.new("Chip clock", "#{run.cpc ? CPC_AY_CLOCK_HZ : ZX_AY_CLOCK_HZ} Hz", true)
      items << Tunes::InfoItem.new("Interrupt rate", "50 Hz")
    end
    items << Tunes::InfoItem.new("Beeper", "#{run.beeper.size} changes of the output") unless run.beeper.empty?
    items
  end

  private def self.hex(value : UInt16) : String
    value.to_s(16).rjust(4, '0')
  end
end
