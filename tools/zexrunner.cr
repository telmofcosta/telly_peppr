# CP/M shim for running ZEXDOC/ZEXALL test suites on our Z80 emulator.
#
# ZEXALL/ZEXDOC are CP/M .com programs that exercise every Z80 instruction
# and compare CRC32 checksums against values from real hardware.
#
# Usage: crystal run tools/zexrunner.cr -- assets/tests/roms/zexdoc.com

require "../src/z80"

if ARGV.empty?
  STDERR.puts "Usage: zexrunner <file.com>"
  exit 1
end

rom_path = ARGV[0]
unless File.exists?(rom_path)
  STDERR.puts "File not found: #{rom_path}"
  exit 1
end

memory = Z80::FlatMemory.new
rom_data = File.read(rom_path).to_slice
rom_data.each_with_index do |byte, i|
  memory.write((0x0100 + i).to_u16, byte)
end

# Place HALT at 0x0000 (program exit) and 0x0005 (BDOS entry)
memory.write(0x0000_u16, 0x76_u8)
memory.write(0x0005_u16, 0x76_u8)

cpu = Z80::CPU.new(memory: memory, io: Z80::NullIO.new)
cpu.pc = 0x0100_u16
cpu.sp = 0xFFFE_u16

# Push 0x0000 as return address
memory.write(0xFFFE_u16, 0x00_u8)
memory.write(0xFFFF_u16, 0x00_u8)

instructions = 0_i64
start_time = Time.instant

loop do
  cpu.step
  instructions += 1

  if cpu.halted?
    case cpu.pc
    when 0x0000
      break
    when 0x0005
      case cpu.c
      when 2_u8
        print cpu.e.chr
      when 9_u8
        addr = cpu.de
        loop do
          ch = memory.read(addr)
          break if ch == '$'.ord
          print ch.chr
          addr = addr &+ 1
        end
      end
      STDOUT.flush

      # Simulate RET from BDOS: pop return address manually
      cpu.halted = false
      lo = memory.read(cpu.sp).to_u16
      cpu.sp = cpu.sp &+ 1
      hi = memory.read(cpu.sp).to_u16
      cpu.sp = cpu.sp &+ 1
      cpu.pc = (hi << 8) | lo
    else
      STDERR.puts "\nCPU halted at unexpected address: 0x#{cpu.pc.to_s(16).rjust(4, '0')}"
      break
    end
  end

  if instructions % 100_000_000 == 0
    elapsed = (Time.instant - start_time).total_seconds
    mhz = (cpu.tstates.to_f64 / elapsed) / 1_000_000
    STDERR.print "\r#{instructions / 1_000_000}M instructions, #{cpu.tstates} T-states, #{mhz.round(1)} MHz effective"
  end
end

elapsed = (Time.instant - start_time).total_seconds
STDERR.puts "\n\nCompleted: #{instructions} instructions, #{cpu.tstates} T-states in #{elapsed.round(2)}s"
mhz = (cpu.tstates.to_f64 / elapsed) / 1_000_000
STDERR.puts "Effective speed: #{mhz.round(1)} MHz (ZX Spectrum = 3.5 MHz)"
