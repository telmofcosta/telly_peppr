# What the Spec256 colour engine needs from a machine's memory: its RAM pages
# (laid end to end, in the order `ram_pages` gives them), where an address
# falls in them, and a read that does not fire the debugger hook.
module Spectrum::Memory::RamMapped
  abstract def ram_pages : Array(Bytes)

  # Where `address` falls in `ram_pages` laid end to end, or -1 for ROM.
  abstract def ram_offset(address : UInt16) : Int32

  abstract def peek(address : UInt16) : UInt8

  # The 16 KB 48K BASIC ROM (the 48K machine's only ROM, ROM 1 on a 128K), and
  # whether it is the ROM at 0x0000 now.
  abstract def basic_rom : Bytes
  abstract def basic_rom_active? : Bool
end
