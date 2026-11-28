# Loader for TZX tape image files (v1.x).
#
# The TZX format stores tape data as a sequence of blocks, each describing
# pulse timings for the EAR signal. This loader parses the file and converts
# all supported block types into a flat pulse sequence in a `Spectrum::Tape::Cassette`.
#
# Supported block types:
#   0x10 - Standard Speed Data Block (ROM timing)
#   0x11 - Turbo Speed Data Block (custom timing)
#   0x12 - Pure Tone (repeated identical pulses)
#   0x13 - Pulse Sequence (variable-length pulses)
#   0x14 - Pure Data Block (data without pilot/sync)
#   0x15 - Direct Recording (raw sampled data)
#   0x20 - Pause / Stop the Tape
#   0x21 - Group Start (metadata, skipped)
#   0x22 - Group End (no body, skipped)
#   0x24 - Loop Start
#   0x25 - Loop End
#   0x23 - Jump to Block
#   0x26 - Call Sequence
#   0x27 - Return from Sequence
#   0x28 - Select Block (plays on with the next block)
#   0x2A - Stop the Tape if in 48K mode
#   0x2B - Set Signal Level
#   0x30 - Text Description (metadata, emitted as a UI row)
#   0x31 - Message Block (metadata, emitted as a UI row)
#   0x32 - Archive Info (metadata, one UI row per field)
#   0x33 - Hardware Type (metadata, one UI row per entry)
#   0x35 - Custom Info Block (metadata, emitted as a UI row)
#   0x5A - Glue Block (concatenation marker, skipped)
#
# Blocks 0x16-0x18, 0x34 and 0x40 are framed and not played. Unknown blocks with
# IDs >= 0x20 use the General Extension Rule (first 4 bytes after the ID are the
# block length) and are skipped safely.
#
# See assets/docs/TZX File Format.html for the full specification.
module Spectrum::Tape::TzxFile
  # TZX file signature: "ZXTape!" followed by EOF marker 0x1A.
  SIGNATURE = Bytes[0x5A, 0x58, 0x54, 0x61, 0x70, 0x65, 0x21, 0x1A]

  # Standard ROM timing constants (T-states), used by block 0x10.
  PILOT_PULSE   = 2168 # length of each pilot pulse
  SYNC_FIRST    =  667 # first sync pulse
  SYNC_SECOND   =  735 # second sync pulse
  ZERO_PULSE    =  855 # half-period for a 0 bit
  ONE_PULSE     = 1710 # half-period for a 1 bit
  HEADER_PILOTS = 8063 # pilot pulses for header blocks (flag < 128)
  DATA_PILOTS   = 3223 # pilot pulses for data blocks (flag >= 128)

  # Spectrum clock speed for converting milliseconds to T-states.
  CLOCK_HZ = 3_500_000

  # Most blocks one load plays: stops a Jump or a Loop that never ends.
  MAX_BLOCKS_PLAYED = 1_000_000

  # One Call Sequence block being played: the block that made the call, the
  # relative offsets of the sequences it calls and the one running now.
  private class CallFrame
    getter call_index : Int32
    getter offsets : Array(Int32)
    property step : Int32 = 0

    def initialize(@call_index, @offsets)
    end
  end

  # Loads a TZX file and returns a `Spectrum::Tape::Cassette` with all pulses.
  #
  # Raises `ArgumentError` only when the file is not a usable TZX at all (too
  # small for the header, or an invalid signature). A malformed or truncated
  # block mid-stream is *not* fatal: parsing stops there and the cassette keeps
  # every block decoded before it, so a TZX that is valid up front (e.g. a
  # TOSEC dump truncated or padded at the tail) still loads its game.
  # ameba:disable Metrics/CyclomaticComplexity
  def self.load(path : String, is_48k : Bool = true) : Spectrum::Tape::Cassette
    data = File.read(path).to_slice
    raise ArgumentError.new("TZX file too small for header") if data.size < 10

    # Validate the 8-byte signature.
    unless data[0, 8] == SIGNATURE
      raise ArgumentError.new("Invalid TZX signature")
    end

    tape = Spectrum::Tape::Cassette.new
    starts = block_starts(data)

    # Loop state for block 0x24/0x25 and the stack of Call blocks (0x26/0x27).
    loop_start_index = 0
    loop_count = 0
    calls = [] of CallFrame

    # Loader name detected from metadata (Group Start, Archive Info, Text
    # Description). Persists across blocks as a fallback when block-data
    # detection (string scan / Z80 fingerprint) yields nothing.
    metadata_loader : String? = nil

    begin
      index = 0
      played = 0
      while index < starts.size && played < MAX_BLOCKS_PLAYED
        pos = starts[index]
        block_id = data[pos]
        pos += 1
        next_index = index + 1
        played += 1

        case block_id
        when 0x10
          parse_standard_speed(data, pos, tape, metadata_loader)
        when 0x11
          parse_turbo_speed(data, pos, tape, metadata_loader)
        when 0x12
          parse_pure_tone(data, pos, tape)
        when 0x13
          parse_pulse_sequence(data, pos, tape)
        when 0x14
          parse_pure_data(data, pos, tape, metadata_loader)
        when 0x15
          parse_direct_recording(data, pos, tape)
        when 0x19
          parse_generalized_data(data, pos, tape, metadata_loader)
        when 0x20
          parse_pause(data, pos, tape)
        when 0x21
          # Group Start - extract group name and check for loader fingerprints. SpeedLock and other
          # commercial loaders often label their code with group names like "SpeedLock 4 Block 1".
          ensure_bytes(data, pos, 1)
          name_len = data[pos]
          group_name = ""
          if name_len > 0
            group_name = String.new(data[pos + 1, name_len])
            detected = Spectrum::Tape::LoaderDetector.detect_from_text(group_name)
            metadata_loader = detected if detected
          end
          tape.add_event(Spectrum::Tape::Event.new(
            :group_start, "Group Start", group_name, tape.pulses.size))
        when 0x22
          # Group End - no body.
          tape.add_event(Spectrum::Tape::Event.new(
            :group_end, "Group End", "", tape.pulses.size))
        when 0x24
          # Loop Start - record position for replay.
          ensure_bytes(data, pos, 2)
          iterations = read16(data, pos)
          loop_count = iterations - 1 # first iteration is the current pass
          loop_start_index = index + 1
          tape.add_event(Spectrum::Tape::Event.new(
            :loop_start, "Loop Start", "#{iterations} iterations", tape.pulses.size))
        when 0x25
          # Loop End - jump back if iterations remain.
          if loop_count == 0
            # Emit the event only on the final pass; otherwise we'd record one
            # per iteration of the loop body.
            tape.add_event(Spectrum::Tape::Event.new(
              :loop_end, "Loop End", "", tape.pulses.size))
          end
          if loop_count > 0
            loop_count -= 1
            next_index = loop_start_index
          end
        when 0x23
          # Jump to Block - signed relative offset in blocks. Offset 0 would loop forever.
          ensure_bytes(data, pos, 2)
          offset = read_signed16(data, pos)
          tape.add_event(Spectrum::Tape::Event.new(
            :jump, "Jump", "to block #{offset >= 0 ? "+" : ""}#{offset}", tape.pulses.size))
          break if offset == 0
          next_index = index + offset
        when 0x26
          # Call Sequence - runs the blocks at each relative offset in turn; Return ends one of them.
          ensure_bytes(data, pos, 2)
          count = read16(data, pos)
          ensure_bytes(data, pos + 2, count * 2)
          offsets = Array(Int32).new(count) { |i| read_signed16(data, pos + 2 + i * 2) }
          tape.add_event(Spectrum::Tape::Event.new(
            :call, "Call Sequence", "#{count} calls", tape.pulses.size))
          unless offsets.empty?
            calls << CallFrame.new(index, offsets)
            next_index = index + offsets[0]
          end
        when 0x27
          # Return from Sequence - on to the next call of the sequence, or after the Call block.
          tape.add_event(Spectrum::Tape::Event.new(
            :return, "Return", "", tape.pulses.size))
          if frame = calls.last?
            frame.step += 1
            if frame.step < frame.offsets.size
              next_index = frame.call_index + frame.offsets[frame.step]
            else
              calls.pop
              next_index = frame.call_index + 1
            end
          end
        when 0x28
          # Select Block - the choice is the player's, so the tape plays on with the next block.
          ensure_bytes(data, pos, 3)
          tape.add_event(Spectrum::Tape::Event.new(
            :select, "Select Block", "#{data[pos + 2]} choices, plays on with the next block",
            tape.pulses.size))
        when 0x16, 0x17, 0x18
          # C64 ROM / turbo data, CSW recording: framed, not played.
          tape.add_event(Spectrum::Tape::Event.new(
            :unsupported, "Not played", "block 0x#{block_id.to_s(16)}", tape.pulses.size))
        when 0x34, 0x40
          # Emulation Info and Snapshot: obsolete blocks, framed and ignored.
          tape.add_event(Spectrum::Tape::Event.new(
            :unsupported, "Not played", "block 0x#{block_id.to_s(16)}", tape.pulses.size))
        when 0x2A
          # Stop the Tape if in 48K mode - 4-byte block length (always 0).
          ensure_bytes(data, pos, 4)
          pulse_start_2a = tape.pulses.size
          # Only emit the stop sentinel on a true 48K machine; on 128K/+2/+2A/+3
          # the block is a no-op (the UI event is still recorded for visibility).
          tape.add_stop_marker if is_48k
          tape.add_event(Spectrum::Tape::Event.new(
            :stop_if48_k, "Stop Tape if 48K", is_48k ? "" : "ignored (non-48K)",
            pulse_start_2a, tape.pulses.size - pulse_start_2a))
        when 0x2B
          # Set Signal Level - 5 bytes: 4-byte length (always 1) + 1-byte level.
          # Sets the tape's current signal level before the next data block.
          ensure_bytes(data, pos, 5)
          level = data[pos + 4] != 0
          tape.level = level
          tape.add_event(Spectrum::Tape::Event.new(
            :signal_level, "Set Signal Level", level ? "high" : "low",
            tape.pulses.size))
        when 0x30
          # Text Description - scan for loader fingerprints AND emit as row.
          ensure_bytes(data, pos, 1)
          text_len = data[pos]
          if text_len > 0
            text = String.new(data[pos + 1, text_len])
            detected = Spectrum::Tape::LoaderDetector.detect_from_text(text)
            metadata_loader = detected if detected
            tape.add_event(Spectrum::Tape::Event.new(
              :text_description, "Comment", text.strip, tape.pulses.size))
          end
        when 0x31
          # Message Block - scan message text for loader fingerprints AND emit.
          ensure_bytes(data, pos, 2)
          display_time = data[pos]
          msg_len = data[pos + 1]
          if msg_len > 0
            text = String.new(data[pos + 2, msg_len])
            detected = Spectrum::Tape::LoaderDetector.detect_from_text(text)
            metadata_loader = detected if detected
            tape.add_event(Spectrum::Tape::Event.new(
              :message_block, "Message",
              "(#{display_time}s) #{text.strip}", tape.pulses.size))
          end
        when 0x32
          # Archive Info - emit one row per field, mapping field types to human-readable labels. Still
          # extracts field 0x07 / 0xFF for loader fingerprinting as before.
          # The strings are walked one by one; the block's own length field is not used.
          ensure_bytes(data, pos, 3)
          num_strings = data[pos + 2].to_i
          inner_pos = pos + 3
          num_strings.times do
            field_type = data[inner_pos]
            field_len = data[inner_pos + 1]
            if field_len > 0
              field_text = String.new(data[inner_pos + 2, field_len]).strip
              if field_type == 0x07
                detected = Spectrum::Tape::LoaderDetector.detect_from_text(field_text)
                # If field 0x07 carries a generic non-loader word (e.g. "custom", "various", "unknown
                # loader" for compilations or un-catalogued tapes), don't treat it as a loader name -
                # let block-data detection take over.
                metadata_loader = detected || informative_loader_text(field_text)
              elsif field_type == 0xFF
                detected = Spectrum::Tape::LoaderDetector.detect_from_text(field_text)
                metadata_loader = detected if detected && !metadata_loader
              end
              tape.add_event(Spectrum::Tape::Event.new(
                :archive_info, archive_info_field_name(field_type),
                field_text, tape.pulses.size))
            end
            inner_pos += 2 + field_len
          end
        when 0x33
          # Hardware Type - list which machines / extensions the tape uses.
          ensure_bytes(data, pos, 1)
          num = data[pos]
          ensure_bytes(data, pos + 1, num * 3)
          num.to_i.times do |idx|
            base = pos + 1 + idx * 3
            type_id = data[base]
            hw_id = data[base + 1]
            info = data[base + 2]
            tape.add_event(Spectrum::Tape::Event.new(
              :hardware_type, "Hardware",
              "type=0x#{type_id.to_s(16).rjust(2, '0')} id=0x#{hw_id.to_s(16).rjust(2, '0')} " \
              "info=#{hardware_info_label(info)}",
              tape.pulses.size))
          end
        when 0x35
          # Custom Info Block - 16-byte identifier + length-prefixed payload.
          ensure_bytes(data, pos, 20)
          ident = String.new(data[pos, 16]).strip
          block_len = read32(data, pos + 16)
          tape.add_event(Spectrum::Tape::Event.new(
            :custom_info, "Custom Info",
            "#{ident} (#{block_len} bytes)", tape.pulses.size))
        when 0x5A
          # Glue Block - 9 bytes (signature repeat), skip.
          ensure_bytes(data, pos, 9)
        else
          # Unknown block, skipped by the General Extension Rule.
          tape.add_event(Spectrum::Tape::Event.new(
            :unsupported, "Not played", "unknown block 0x#{block_id.to_s(16)}", tape.pulses.size))
        end
        index = next_index
        break if index < 0
      end
    rescue IndexError | ArgumentError
      # A malformed or truncated block stops parsing here; every block decoded
      # before it is kept, so the valid prefix of the tape still loads.
    end

    tape
  end

  # Offsets in *data* of the blocks that can be read whole, in file order. The
  # list ends at the first block that is malformed or runs past the end of the
  # file, so every block before it still loads.
  private def self.block_starts(data : Bytes) : Array(Int32)
    starts = [] of Int32
    pos = 10 # past the header (8 signature + 2 version bytes)
    begin
      while pos < data.size
        size = block_size(data, pos + 1, data[pos])
        break if pos + 1 + size > data.size
        starts << pos
        pos += 1 + size
      end
    rescue IndexError | ArgumentError
    end
    starts
  end

  # Blocks whose size after the id never varies.
  FIXED_BLOCK_SIZES = {
    0x12_u8 => 4, 0x20_u8 => 2, 0x22_u8 => 0, 0x23_u8 => 2, 0x24_u8 => 2, 0x25_u8 => 0,
    0x27_u8 => 0, 0x2A_u8 => 4, 0x2B_u8 => 5, 0x34_u8 => 8, 0x5A_u8 => 9,
  }

  # Bytes after the block id that block *id* occupies, read from the block's own
  # fields.
  private def self.block_size(data : Bytes, pos : Int32, id : UInt8) : Int32
    FIXED_BLOCK_SIZES[id]? || data_block_size(data, pos, id) || text_block_size(data, pos, id) ||
      length_block_size(data, pos, id)
  end

  # Data blocks 0x10-0x15, which end in a data length.
  private def self.data_block_size(data : Bytes, pos : Int32, id : UInt8) : Int32?
    case id
    when 0x10 then 4 + read16_at(data, pos + 2)
    when 0x11 then 0x12 + read24_at(data, pos + 0x0F)
    when 0x13 then 1 + data[pos].to_i32 * 2
    when 0x14 then 0x0A + read24_at(data, pos + 0x07)
    when 0x15 then 8 + read24_at(data, pos + 0x05)
    end
  end

  # Blocks with their own counts: groups, calls, selections and descriptions.
  private def self.text_block_size(data : Bytes, pos : Int32, id : UInt8) : Int32?
    case id
    when 0x21, 0x30 then 1 + data[pos].to_i32
    when 0x26       then 2 + read16_at(data, pos) * 2
    when 0x28       then 2 + read16_at(data, pos)
    when 0x31       then 2 + data[pos + 1].to_i32
    when 0x32       then archive_info_size(data, pos)
    when 0x33       then 1 + data[pos].to_i32 * 3
    end
  end

  # Blocks that start with a length: 0x16-0x19, Custom Info, Snapshot and the
  # blocks that follow the General Extension Rule.
  private def self.length_block_size(data : Bytes, pos : Int32, id : UInt8) : Int32
    case id
    when 0x35 then 20 + read32(data, pos + 16)
    when 0x40 then 4 + read24_at(data, pos + 1)
    when 0x16, 0x17, 0x18, 0x19
      4 + read32(data, pos)
    else
      raise ArgumentError.new("Unknown TZX block ID 0x#{id.to_s(16).rjust(2, '0')}") if id < 0x20
      4 + read32(data, pos) # General Extension Rule: a 4-byte length follows the id
    end
  end

  # Archive Info is walked string by string; its own length field is not used.
  private def self.archive_info_size(data : Bytes, pos : Int32) : Int32
    cursor = pos + 3
    data[pos + 2].times do
      cursor += 2 + data[cursor + 1]
    end
    cursor - pos
  end

  private def self.read16_at(data : Bytes, offset : Int32) : Int32
    ensure_bytes(data, offset, 2)
    read16(data, offset)
  end

  private def self.read24_at(data : Bytes, offset : Int32) : Int32
    ensure_bytes(data, offset, 3)
    read24(data, offset)
  end

  # Reads a little-endian signed 16-bit value.
  private def self.read_signed16(data : Bytes, offset : Int32) : Int32
    value = read16(data, offset)
    value >= 0x8000 ? value - 0x10000 : value
  end

  # Parses a Standard Speed Data Block (ID 0x10).
  #
  # Uses fixed ROM timing. The pilot tone length depends on the flag byte:
  # 8063 pulses for headers (flag < 128, or an empty block), 3223 for data blocks.
  private def self.parse_standard_speed(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette,
                                        archive_loader : String?) : Int32
    ensure_bytes(data, pos, 4)
    pause_ms = read16(data, pos)
    data_len = read16(data, pos + 2)
    ensure_bytes(data, pos + 4, data_len)

    block_data = data[pos + 4, data_len]
    pulse_start = tape.pulses.size

    # Pilot tone - count depends on flag byte.
    pilot_count = data_len > 0 && block_data[0] >= 128 ? DATA_PILOTS : HEADER_PILOTS
    pilot_count.times { tape.add_pulse(PILOT_PULSE) }

    # Sync pulses.
    tape.add_pulse(SYNC_FIRST)
    tape.add_pulse(SYNC_SECOND)

    # Data bits - each bit is two identical pulses (one full period).
    encode_data_bits(tape, block_data, data_len, 8, ZERO_PULSE, ONE_PULSE)

    # Pause after block.
    add_pause_pulses(tape, pause_ms) if pause_ms > 0

    name = extract_header_name(block_data, data_len) || "Data (#{data_len} bytes)"
    loader = Spectrum::Tape::LoaderDetector.detect(block_data) || archive_loader
    record_segment(tape, 0x10_u8, pulse_start, name, data_len, loader)
    tape.add_block(block_data.dup)

    pos + 4 + data_len
  end

  # Parses a Turbo Speed Data Block (ID 0x11).
  #
  # All timing parameters are specified in the block header.
  private def self.parse_turbo_speed(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette,
                                     archive_loader : String?) : Int32
    ensure_bytes(data, pos, 0x12)
    pilot_len = read16(data, pos + 0x00)
    sync1_len = read16(data, pos + 0x02)
    sync2_len = read16(data, pos + 0x04)
    zero_len = read16(data, pos + 0x06)
    one_len = read16(data, pos + 0x08)
    pilot_count = read16(data, pos + 0x0A)
    used_bits = data[pos + 0x0C]
    pause_ms = read16(data, pos + 0x0D)
    data_len = read24(data, pos + 0x0F)
    ensure_bytes(data, pos + 0x12, data_len)

    block_data = data[pos + 0x12, data_len]
    pulse_start = tape.pulses.size

    # Pilot tone.
    pilot_count.times { tape.add_pulse(pilot_len) }

    # Sync pulses.
    tape.add_pulse(sync1_len)
    tape.add_pulse(sync2_len)

    # Data bits.
    encode_data_bits(tape, block_data, data_len, used_bits, zero_len, one_len)

    # Pause after block.
    add_pause_pulses(tape, pause_ms) if pause_ms > 0

    name = extract_header_name(block_data, data_len) || "Turbo (#{data_len} bytes)"
    loader = Spectrum::Tape::LoaderDetector.detect(block_data) || archive_loader
    record_segment(tape, 0x11_u8, pulse_start, name, data_len, loader)

    pos + 0x12 + data_len
  end

  # Parses a Pure Tone block (ID 0x12).
  #
  # Generates *count* identical pulses of the given length.
  private def self.parse_pure_tone(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette) : Int32
    ensure_bytes(data, pos, 4)
    pulse_len = read16(data, pos)
    count = read16(data, pos + 2)
    pulse_start = tape.pulses.size
    count.times { tape.add_pulse(pulse_len) }
    detail = count == 1 ? "#{pulse_len} tstates" : "#{pulse_len} tstates × #{count}"
    tape.add_event(Spectrum::Tape::Event.new(
      :pure_tone, "Pure Tone", detail, pulse_start, tape.pulses.size - pulse_start))
    pos + 4
  end

  # Parses a Pulse Sequence block (ID 0x13).
  #
  # Each pulse has its own duration. Up to 255 pulses.
  private def self.parse_pulse_sequence(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette) : Int32
    ensure_bytes(data, pos, 1)
    count = data[pos]
    ensure_bytes(data, pos + 1, count * 2)
    pulse_start = tape.pulses.size
    count.times do |i|
      tape.add_pulse(read16(data, pos + 1 + i * 2).to_i32)
    end
    tape.add_event(Spectrum::Tape::Event.new(
      :pulse_sequence, "List of Pulses", "#{count} pulses", pulse_start,
      tape.pulses.size - pulse_start))
    pos + 1 + count * 2
  end

  # Parses a Pure Data Block (ID 0x14).
  #
  # Data without pilot or sync pulses - just the bit-encoded data.
  private def self.parse_pure_data(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette,
                                   archive_loader : String? = nil) : Int32
    ensure_bytes(data, pos, 0x0A)
    zero_len = read16(data, pos + 0x00)
    one_len = read16(data, pos + 0x02)
    used_bits = data[pos + 0x04]
    pause_ms = read16(data, pos + 0x05)
    data_len = read24(data, pos + 0x07)
    ensure_bytes(data, pos + 0x0A, data_len)

    block_data = data[pos + 0x0A, data_len]
    pulse_start = tape.pulses.size

    encode_data_bits(tape, block_data, data_len, used_bits, zero_len, one_len)

    add_pause_pulses(tape, pause_ms) if pause_ms > 0

    loader = Spectrum::Tape::LoaderDetector.detect(block_data) || archive_loader
    record_segment(tape, 0x14_u8, pulse_start, "Pure data (#{data_len} bytes)", data_len, loader)

    pos + 0x0A + data_len
  end

  # Parses a Direct Recording block (ID 0x15).
  #
  # Raw sampled data - each bit represents a signal level at the given
  # sample rate. Consecutive same-level samples are merged into single pulses.
  private def self.parse_direct_recording(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette) : Int32
    ensure_bytes(data, pos, 8)
    tstates_per_sample = read16(data, pos + 0x00)
    pause_ms = read16(data, pos + 0x02)
    used_bits = {data[pos + 0x04].to_i32, 8}.min
    data_len = read24(data, pos + 0x05)
    ensure_bytes(data, pos + 0x08, data_len)

    block_data = data[pos + 0x08, data_len]
    pulse_start = tape.pulses.size

    # Convert sampled bits into pulses by run-length encoding same-level runs; each
    # run is held at the level of its samples.
    current_level = false
    run_length = 0

    total_bits = data_len > 0 ? (data_len - 1) * 8 + used_bits : 0
    total_bits.times do |bit_index|
      byte_idx = bit_index >> 3
      bit_pos = 7 - (bit_index & 7)
      sample = (block_data[byte_idx] >> bit_pos) & 1 == 1

      if sample == current_level
        run_length += 1
      else
        # Emit the completed run at the level its samples had.
        tape.add_pulse_at(run_length * tstates_per_sample, current_level) if run_length > 0
        current_level = sample
        run_length = 1
      end
    end

    # Emit final run.
    tape.add_pulse_at(run_length * tstates_per_sample, current_level) if run_length > 0

    add_pause_pulses(tape, pause_ms) if pause_ms > 0

    tape.add_event(Spectrum::Tape::Event.new(
      :direct_recording, "Direct Recording", "#{data_len} bytes", pulse_start,
      tape.pulses.size - pulse_start))

    pos + 0x08 + data_len
  end

  # Parses a Pause / Stop the Tape block (ID 0x20).
  #
  # Duration 0 means "stop the tape". The tape player will stop when it
  # reaches this point because there are no more pulses until the next block.
  # A non-zero duration inserts a pause of that length.
  private def self.parse_pause(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette) : Int32
    ensure_bytes(data, pos, 2)
    pause_ms = read16(data, pos)
    pulse_start = tape.pulses.size
    if pause_ms == 0
      tape.add_stop_marker
      tape.add_event(Spectrum::Tape::Event.new(
        :pause, "Pause", "stop the tape", pulse_start, tape.pulses.size - pulse_start))
    else
      add_pause_pulses(tape, pause_ms)
      tape.add_event(Spectrum::Tape::Event.new(
        :pause, "Pause", "#{pause_ms} ms", pulse_start, tape.pulses.size - pulse_start))
    end
    pos + 2
  end

  # Parses a Generalized Data Block (ID 0x19, TZX 1.20).
  #
  # Pilot/sync and data each come with a table of symbols. A symbol is up to NPP (pilot/sync) or
  # NPD (data) pulses; a zero-length pulse after the first one ends it early. Bits 0-1 of a
  # symbol's flags set the level of its first pulse only: 0 makes an edge, 1 keeps the current
  # level, 2 forces low and 3 forces high. Pilot/sync is a list of (symbol, repeats) pairs; data is
  # a stream of NB-bit symbol indexes, NB = ceil(log2(ASD)).
  #
  # The spec does not give the bit order of the data stream. libspectrum (tape.c,
  # get_generalised_data_bit) reads it most significant bit first, and so does this.
  #
  # The layout must fill the block length exactly and every symbol index must be in its table;
  # otherwise the block is malformed and ends the tape. Both are checked before any pulse is added.
  private def self.parse_generalized_data(data : Bytes, pos : Int32, tape : Spectrum::Tape::Cassette,
                                          archive_loader : String?) : Int32
    ensure_bytes(data, pos, 4)
    block_end = pos + 4 + read32(data, pos)
    raise ArgumentError.new("TZX 0x19 block too short") if block_end - pos < 18
    ensure_bytes(data, pos, block_end - pos)
    pause_ms = read16(data, pos + 0x04)
    totp = read32(data, pos + 0x06)
    npp = data[pos + 0x0A].to_i32
    asp = alphabet_size(data[pos + 0x0B])
    totd = read32(data, pos + 0x0C)
    npd = data[pos + 0x10].to_i32
    asd = alphabet_size(data[pos + 0x11])

    # Layout: the tables are present only when their stream is not empty.
    cursor = (pos + 0x12).to_i64
    pilot_table = cursor
    cursor += (2 * npp + 1) * asp if totp > 0
    pilot_stream = cursor
    cursor += totp.to_i64 * 3
    data_table = cursor
    cursor += (2 * npd + 1) * asd if totd > 0
    data_stream = cursor
    nb = bits_per_symbol(asd)
    stream_bytes = (nb.to_i64 * totd + 7) // 8
    cursor += stream_bytes
    raise ArgumentError.new("TZX 0x19 block length does not match its fields") unless cursor == block_end

    pilot = Array({Int32, Int32}).new(totp) do |i|
      at = pilot_stream.to_i32 + i * 3
      {data[at].to_i32, read16(data, at + 1)}
    end
    raise ArgumentError.new("TZX 0x19 pilot symbol out of range") if pilot.any? { |(symbol, _)| symbol >= asp }

    symbols = Array(Int32).new(totd) do |i|
      symbol = 0
      nb.times do |b|
        bit = i.to_i64 * nb + b
        symbol = (symbol << 1) | ((data[data_stream + (bit >> 3)] >> (7 - (bit & 7))) & 1)
      end
      symbol
    end
    raise ArgumentError.new("TZX 0x19 data symbol out of range") if symbols.any? { |symbol| symbol >= asd }

    pulse_start = tape.pulses.size
    pilot.each do |(symbol, repeats)|
      repeats.times { play_symbol(tape, data, pilot_table.to_i32 + symbol * (2 * npp + 1), npp) }
    end
    symbols.each do |symbol|
      play_symbol(tape, data, data_table.to_i32 + symbol * (2 * npd + 1), npd)
    end
    add_pause_pulses(tape, pause_ms) if pause_ms > 0

    stream = data[data_stream.to_i32, stream_bytes.to_i32]
    loader = Spectrum::Tape::LoaderDetector.detect(stream) || archive_loader
    record_segment(tape, 0x19_u8, pulse_start, "Generalized (#{stream_bytes} bytes)", stream_bytes.to_i32, loader)
    block_end
  end

  # ASP and ASD: a table of 0 symbols means 256.
  private def self.alphabet_size(byte : UInt8) : Int32
    byte == 0 ? 256 : byte.to_i32
  end

  # NB = ceil(log2(ASD)): 0 bits for a one-symbol table, 8 for 256 symbols.
  private def self.bits_per_symbol(alphabet : Int32) : Int32
    bits = 0
    while (1 << bits) < alphabet
      bits += 1
    end
    bits
  end

  # Plays one SYMDEF at *offset*: a flags byte, then *max_pulses* 16-bit pulse lengths. The first
  # pulse always plays (a zero length is an edge that takes no time, or only a level change); a
  # zero length after it ends the symbol.
  private def self.play_symbol(tape : Spectrum::Tape::Cassette, data : Bytes, offset : Int32,
                               max_pulses : Int32) : Nil
    polarity = data[offset] & 0x03
    max_pulses.times do |j|
      length = read16(data, offset + 1 + j * 2)
      break if j > 0 && length == 0
      if j > 0 || polarity == 0
        tape.add_pulse(length)
      else
        level = polarity == 1 ? tape.level? : polarity == 3
        if length > 0
          tape.add_pulse_at(length, level)
        else
          tape.level = level
        end
      end
    end
  end

  # Encodes data bytes as pulse pairs (two pulses per bit, MSB first).
  #
  # Each bit produces two identical pulses (one full period):
  #   0-bit → two pulses of *zero_len* T-states
  #   1-bit → two pulses of *one_len* T-states
  #
  # The last byte may use fewer than 8 bits, controlled by *used_bits_last*.
  # A value above 8 counts as 8, and a value of 0 leaves the last byte without
  # any bits, as libspectrum and ZEsarUX read it.
  private def self.encode_data_bits(tape : Spectrum::Tape::Cassette, block_data : Bytes,
                                    data_len : Int32, used_bits_last : Int32,
                                    zero_len : Int32, one_len : Int32) : Nil
    effective_last = {used_bits_last, 8}.min
    data_len.times do |byte_idx|
      byte = block_data[byte_idx]
      bits_in_byte = (byte_idx == data_len - 1) ? effective_last : 8

      bits_in_byte.times do |bit|
        pulse_len = (byte & (0x80 >> bit)) != 0 ? one_len : zero_len
        tape.add_pulse(pulse_len)
        tape.add_pulse(pulse_len)
      end
    end
  end

  # Converts a pause duration in milliseconds to pulse(s).
  #
  # Per the TZX spec (Rules & Definitions §2): "To ensure that the last
  # edge produced is properly finished there should be at least 1 ms pause
  # of the opposite level and only after that the pulse should go to low.
  # At the end of a Pause block the current pulse level is low."
  # We split the pause into two entries: a 1ms pulse at the opposite of
  # the last pulse level (an edge that completes the previous half-cycle),
  # then the remainder forced LOW. With toggle-first `add_pulse`, the 1ms
  # edge is naturally at !@level - exactly the "opposite level" the spec
  # asks for.
  # Int64 arithmetic avoids overflow (65535ms ≈ 229M T-states).
  private def self.add_pause_pulses(tape : Spectrum::Tape::Cassette, pause_ms : Int32) : Nil
    return if pause_ms <= 0
    total_tstates : Int64 = pause_ms.to_i64 * CLOCK_HZ // 1000

    edge_tstates : Int64 = CLOCK_HZ.to_i64 // 1000 # 3500 T-states = 1ms
    tape.add_pulse(edge_tstates)
    remaining : Int64 = total_tstates - edge_tstates
    tape.add_pulse_at(remaining, false) if remaining > 0
  end

  # Reads a little-endian 16-bit value.
  private def self.read16(data : Bytes, offset : Int32) : Int32
    data[offset].to_i32 | (data[offset + 1].to_i32 << 8)
  end

  # Reads a little-endian 24-bit value (3 bytes).
  private def self.read24(data : Bytes, offset : Int32) : Int32
    data[offset].to_i32 | (data[offset + 1].to_i32 << 8) | (data[offset + 2].to_i32 << 16)
  end

  # Reads a little-endian 32-bit length as Int32; a value that does not fit is malformed.
  private def self.read32(data : Bytes, offset : Int32) : Int32
    value = data[offset].to_u32 | (data[offset + 1].to_u32 << 8) |
            (data[offset + 2].to_u32 << 16) | (data[offset + 3].to_u32 << 24)
    raise ArgumentError.new("TZX length #{value} out of range") if value > Int32::MAX
    value.to_i32
  end

  # Words that some TZX curators put in Archive Info field 0x07 when the
  # actual loader is unknown, mixed across a compilation, or uncatalogued.
  # Treated as "no loader info" so block-data detection can take over.
  GENERIC_LOADER_WORDS = ["custom", "various", "unknown loader", "unknown",
                          "n/a", "none", "standard"]

  private def self.informative_loader_text(text : String) : String?
    t = text.downcase.strip
    return if t.empty?
    GENERIC_LOADER_WORDS.includes?(t) ? nil : text
  end

  # Human-readable label for a TZX 0x32 Archive Info field type. Per the TZX spec; unknown field
  # codes render as their raw byte.
  private def self.archive_info_field_name(field_type : UInt8) : String
    case field_type
    when 0x00 then "Title"
    when 0x01 then "Publisher"
    when 0x02 then "Author(s)"
    when 0x03 then "Year"
    when 0x04 then "Language"
    when 0x05 then "Type"
    when 0x06 then "Price"
    when 0x07 then "Loader"
    when 0x08 then "Origin"
    when 0xFF then "Comment"
    else           "Field 0x#{field_type.to_s(16).rjust(2, '0')}"
    end
  end

  # Per TZX 0x33 spec: the third byte of each hardware entry describes
  # how the tape relates to that machine / extension.
  private def self.hardware_info_label(info : UInt8) : String
    case info
    when 0x00 then "runs"
    when 0x01 then "uses special features"
    when 0x02 then "runs (does not use special features)"
    when 0x03 then "does not run"
    else           "0x#{info.to_s(16).rjust(2, '0')}"
    end
  end

  # Records a segment from pulse_start to the current end of the pulse list,
  # and a matching UI event linked to that segment.
  private def self.record_segment(tape : Spectrum::Tape::Cassette, block_type : UInt8,
                                  pulse_start : Int32, name : String, data_size : Int32,
                                  loader_name : String? = nil) : Nil
    count = tape.pulses.size - pulse_start
    return if count == 0
    tape.add_segment(Spectrum::Tape::Segment.new(name, block_type, pulse_start, count, data_size, loader_name))
    kind, label = case block_type
                  when 0x10_u8 then {Spectrum::Tape::Event::Kind::StandardData, "Standard Speed Data"}
                  when 0x11_u8 then {Spectrum::Tape::Event::Kind::TurboData, "Turbo Speed Data"}
                  when 0x14_u8 then {Spectrum::Tape::Event::Kind::PureData, "Pure Data"}
                  when 0x19_u8 then {Spectrum::Tape::Event::Kind::TurboData, "Generalized Data"}
                  else              {Spectrum::Tape::Event::Kind::StandardData, "Data"}
                  end
    tape.add_event(Spectrum::Tape::Event.new(
      kind, label, name, pulse_start, count, tape.segments.size - 1, loader_name))
  end

  # Extracts the filename from a Spectrum standard tape header block.
  # A header has flag byte < 128, and bytes 2-11 contain the 10-char name.
  private def self.extract_header_name(block_data : Bytes, data_len : Int32) : String?
    return if data_len < 12 || block_data[0] >= 128
    type_name = case block_data[1]
                when 0 then "Program"
                when 1 then "Num array"
                when 2 then "Char array"
                when 3 then "Bytes"
                else        "Data"
                end
    name = String.new(block_data[2, 10]).scrub.strip
    "#{type_name}: #{name}"
  end

  # Raises if there aren't enough bytes remaining at the given position.
  private def self.ensure_bytes(data : Bytes, pos : Int32, needed : Int32) : Nil
    if pos + needed > data.size
      raise ArgumentError.new("TZX file truncated at offset #{pos} (need #{needed} bytes)")
    end
  end
end
