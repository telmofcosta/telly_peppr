# Loader for TAP tape image files.
#
# The TAP format is the simplest Spectrum tape format: a sequence of data
# blocks, each prefixed by a 2-byte little-endian length. Each block is
# converted to pulses using standard ROM timing (identical to TZX block 0x10)
# with a 1-second pause between blocks.
#
# Block layout:
#   Bytes 0-1: data length (little-endian, includes flag and checksum bytes)
#   Bytes 2+:  data (flag byte + payload + checksum)
#
# The flag byte (first data byte) determines the pilot tone length:
#   < 128 → header block (8063 pilot pulses)
#   >= 128 → data block (3223 pilot pulses)
#
# See assets/docs/TZX and TAP File formats - BASin Documentation.html
module Spectrum::Tape::TapFile
  # Standard ROM timing constants (same as TZX).
  PILOT_PULSE   =      2168
  SYNC_FIRST    =       667
  SYNC_SECOND   =       735
  ZERO_PULSE    =       855
  ONE_PULSE     =      1710
  HEADER_PILOTS =      8063
  DATA_PILOTS   =      3223
  PAUSE_MS      =      1000 # 1-second pause between blocks
  CLOCK_HZ      = 3_500_000

  # Loads a TAP file and returns a `Spectrum::Tape::Cassette` with all pulses.
  def self.load(path : String) : Spectrum::Tape::Cassette
    data = File.read(path).to_slice
    tape = Spectrum::Tape::Cassette.new
    pos = 0

    while pos + 2 <= data.size
      block_len = data[pos].to_i32 | (data[pos + 1].to_i32 << 8)
      pos += 2
      break if pos + block_len > data.size

      block_data = data[pos, block_len]
      pulse_start = tape.pulses.size

      # Pilot tone - count depends on flag byte.
      pilot_count = block_len > 0 && block_data[0] >= 128 ? DATA_PILOTS : HEADER_PILOTS
      pilot_count.times { tape.add_pulse(PILOT_PULSE) }

      # Sync pulses.
      tape.add_pulse(SYNC_FIRST)
      tape.add_pulse(SYNC_SECOND)

      # Data bits - each bit is two identical pulses (one full period).
      block_len.times do |byte_idx|
        byte = block_data[byte_idx]
        8.times do |bit|
          pulse_len = (byte & (0x80 >> bit)) != 0 ? ONE_PULSE : ZERO_PULSE
          tape.add_pulse(pulse_len)
          tape.add_pulse(pulse_len)
        end
      end

      # Pause between blocks (1 second). Per TZX spec rules: 1ms at the opposite of the last pulse
      # level (completes the previous half-cycle so the trailing edge is properly finished), then
      # forced LOW for the remainder. With toggle-first `add_pulse`, the 1ms pulse is naturally at
      # the opposite of the last data level.
      edge_tstates : Int64 = CLOCK_HZ.to_i64 // 1000
      remaining : Int64 = PAUSE_MS.to_i64 * CLOCK_HZ // 1000 - edge_tstates
      tape.add_pulse(edge_tstates)
      tape.add_pulse_at(remaining, false)

      # Record segment metadata and raw block data for speed loading.
      name = extract_name(block_data, block_len)
      loader = Spectrum::Tape::LoaderDetector.detect(block_data)
      tape.add_segment(Spectrum::Tape::Segment.new(name, 0x10_u8, pulse_start,
        tape.pulses.size - pulse_start, block_len, loader))
      tape.add_event(Spectrum::Tape::Event.new(
        :standard_data, "Standard Speed Data", name, pulse_start,
        tape.pulses.size - pulse_start, tape.segments.size - 1, loader))
      tape.add_block(block_data.dup)

      pos += block_len
    end

    tape
  end

  # Extracts a display name from a Spectrum tape block.
  # Headers (flag < 128, 19 bytes) contain a type byte and 10-char filename.
  private def self.extract_name(block_data : Bytes, block_len : Int32) : String
    if block_len >= 12 && block_data[0] < 128
      type_name = case block_data[1]
                  when 0 then "Program"
                  when 1 then "Num array"
                  when 2 then "Char array"
                  when 3 then "Bytes"
                  else        "Header"
                  end
      name = String.new(block_data[2, 10]).scrub.strip
      "#{type_name}: #{name}"
    else
      "Data (#{block_len} bytes)"
    end
  end
end
