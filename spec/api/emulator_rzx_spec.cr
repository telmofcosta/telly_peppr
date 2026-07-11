require "spec"
require "compress/zlib"
require "../../src/api"

# End-to-end: build a tiny synthetic RZX file (embedded .z80 snapshot + a
# single-frame input block), feed it through Api::TellyPeppr#load_file, and
# verify the RZX player is attached, drives one frame, and detaches cleanly
# when the recording is exhausted.

private def w16(io : IO, v : UInt16) : Nil
  io.write_byte((v & 0xFF).to_u8)
  io.write_byte((v >> 8).to_u8)
end

private def w32(io : IO, v : UInt32) : Nil
  io.write_byte((v & 0xFF).to_u8)
  io.write_byte(((v >> 8) & 0xFF).to_u8)
  io.write_byte(((v >> 16) & 0xFF).to_u8)
  io.write_byte(((v >> 24) & 0xFF).to_u8)
end

# Minimal compressed v1 .z80 snapshot: 30-byte header (PC nonzero so it's v1)
# + the empty-RAM end marker `00 ED ED 00`. The CPU registers it carries are
# only used to confirm load_file actually applied the snapshot.
private def tiny_z80(pc : UInt16) : Bytes
  io = IO::Memory.new
  io.write_byte(0xAA_u8)                         # A
  io.write_byte(0x55_u8)                         # F
  w16(io, 0_u16)                                 # BC
  w16(io, 0_u16)                                 # HL
  w16(io, pc)                                    # PC (nonzero -> v1)
  w16(io, 0xC000_u16)                            # SP
  io.write_byte(0_u8)                            # I
  io.write_byte(0_u8)                            # R
  io.write_byte(0x20_u8)                         # byte 12: compressed flag
  w16(io, 0_u16)                                 # DE
  w16(io, 0_u16); w16(io, 0_u16); w16(io, 0_u16) # BC'/DE'/HL'
  io.write_byte(0_u8); io.write_byte(0_u8)       # A' / F'
  w16(io, 0_u16); w16(io, 0_u16)                 # IY, IX
  io.write_byte(0_u8); io.write_byte(0_u8)       # IFF1 / IFF2
  io.write_byte(1_u8)                            # IM
  # Empty-RAM compressed payload + end marker.
  io.write(Bytes[0x00_u8, 0xED_u8, 0xED_u8, 0x00_u8])
  io.to_slice
end

private def build_rzx(z80_bytes : Bytes, frames : Array(Tuple(UInt16, Bytes))) : Bytes
  body = IO::Memory.new
  body.write(Bytes[0x52, 0x5A, 0x58, 0x21]) # "RZX!"
  body.write_byte(0_u8)                     # major
  body.write_byte(0x0D_u8)                  # minor
  w32(body, 0_u32)                          # flags

  # Creator block (0x10)
  cb = IO::Memory.new
  pad = Bytes.new(20, 0_u8); "Test".to_slice.copy_to(pad); cb.write(pad)
  w16(cb, 1_u16); w16(cb, 0_u16)
  body.write_byte(0x10_u8)
  w32(body, (5 + cb.size).to_u32)
  body.write(cb.to_slice)

  # Snapshot block (0x30), uncompressed
  sb = IO::Memory.new
  w32(sb, 0_u32) # flags (no external, no compression)
  ext_pad = Bytes.new(4, 0_u8); "Z80".to_slice.copy_to(ext_pad); sb.write(ext_pad)
  w32(sb, z80_bytes.size.to_u32) # USL
  sb.write(z80_bytes)
  body.write_byte(0x30_u8)
  w32(body, (5 + sb.size).to_u32)
  body.write(sb.to_slice)

  # Input recording block (0x80), uncompressed
  ib = IO::Memory.new
  w32(ib, frames.size.to_u32)
  ib.write_byte(0_u8)
  w32(ib, 0_u32) # initial T-states
  w32(ib, 0_u32) # flags
  frames.each do |(ic, ins)|
    w16(ib, ic)
    w16(ib, ins.size.to_u16)
    ib.write(ins)
  end
  body.write_byte(0x80_u8)
  w32(body, (5 + ib.size).to_u32)
  body.write(ib.to_slice)

  body.to_slice
end

# Returns nil if the test assets directory is missing (so the spec can be
# skipped gracefully on a fresh checkout without ROMs vendored in).
private def have_48k_rom? : Bool
  File.exists?("assets/resources/roms/spectrum/48.rom")
end

describe "Api::TellyPeppr RZX integration" do
  it "loads an .rzx, attaches the player, parks at end, and detaches on the next frame" do
    pending! "48K ROM not available" unless have_48k_rom?

    rzx_bytes = build_rzx(
      tiny_z80(0x8000_u16),
      [
        {200_u16, Bytes[0xFF_u8, 0xFF_u8, 0xFF_u8]},
        {200_u16, Bytes[0xFF_u8, 0xFF_u8]},
      ]
    )

    tmp = File.tempfile("rzx_test", ".rzx")
    begin
      File.write(tmp.path, rzx_bytes)
      emu = Api::TellyPeppr.new("48k")

      # Pre-fill memory at PC with NOPs so the CPU loops harmlessly through
      # the M1-fetch target without trying to execute random bytes.
      256.times { |i| emu.cpu.memory.write((0x8000_u16 &+ i).to_u16, 0x00_u8) }

      emu.load_file(tmp.path)

      # Snapshot was applied (PC restored, A loaded).
      emu.cpu.pc.should eq(0x8000_u16)
      emu.cpu.a.should eq(0xAA_u8)
      emu.rzx_player.should_not be_nil
      emu.rzx_player.not_nil!.recording.frame_count.should eq(2)

      # IO bus is now the shim, not the bare ULA.
      emu.cpu.io.should be_a(Spectrum::Rzx::RzxIOShim)

      # Frame 1: 200 fetches.
      before = emu.cpu.m1_fetches
      emu.run_frame
      (emu.cpu.m1_fetches - before).should be >= 200_u64
      emu.rzx_player.should_not be_nil

      # Frame 2: 200 more fetches. Player stays attached at end so the
      # rewind buffer survives; `rzx_at_end?` flips true.
      emu.run_frame
      emu.rzx_player.should_not be_nil
      emu.rzx_at_end?.should be_true
      emu.rzx_just_finished?.should be_false

      # Frame 3: a caller that ignored `rzx_at_end?` (headless escripts,
      # tests, etc.) triggers the run_frame entry guard, which detaches
      # the player and falls through to a normal live frame.
      emu.run_frame
      emu.rzx_player.should be_nil
      emu.rzx_at_end?.should be_false
      emu.rzx_just_finished?.should be_true
      emu.cpu.io.should_not be_a(Spectrum::Rzx::RzxIOShim)
    ensure
      tmp.delete
    end
  end

  it "gracefully detaches on a CPU/recorder IN-count desync instead of crashing" do
    pending! "48K ROM not available" unless have_48k_rom?

    # The recording's first frame claims zero IN reads. We pre-load the
    # CPU at PC=0x8000 with `IN A,(0xFE)` followed by NOPs, so the CPU
    # *will* perform an IN inside the frame. The shim must catch the
    # resulting `IndexError` from the player, fall back to the live
    # IO bus for the byte, mark the player as desynced, and the
    # emulator must detach at the frame boundary - all without raising.
    rzx_bytes = build_rzx(
      tiny_z80(0x8000_u16),
      [
        {200_u16, Bytes.empty},
      ]
    )

    tmp = File.tempfile("rzx_desync_test", ".rzx")
    begin
      File.write(tmp.path, rzx_bytes)
      emu = Api::TellyPeppr.new("48k")

      # IN A,(0xFE) at PC, then NOPs to fill out the M1-fetch target.
      emu.cpu.memory.write(0x8000_u16, 0xDB_u8)
      emu.cpu.memory.write(0x8001_u16, 0xFE_u8)
      (2...256).each { |i| emu.cpu.memory.write((0x8000_u16 &+ i).to_u16, 0x00_u8) }

      emu.load_file(tmp.path)

      # Sanity: snapshot loaded, player attached, shim in place.
      emu.cpu.pc.should eq(0x8000_u16)
      emu.rzx_player.should_not be_nil
      emu.cpu.io.should be_a(Spectrum::Rzx::RzxIOShim)

      # The CPU's IN at 0x8000 hits the desync path. Frame completes
      # without raising; player is marked + detached at frame boundary.
      emu.run_frame
      emu.rzx_player.should be_nil
      emu.rzx_just_finished?.should be_true
      emu.cpu.io.should_not be_a(Spectrum::Rzx::RzxIOShim)
    ensure
      tmp.delete
    end
  end
end
