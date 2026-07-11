module Z80::Flags
  S  = 0x80_u8 # Sign (bit 7)
  Z  = 0x40_u8 # Zero (bit 6)
  Y  = 0x20_u8 # Undocumented (bit 5)
  H  = 0x10_u8 # Half-carry (bit 4)
  X  = 0x08_u8 # Undocumented (bit 3)
  PV = 0x04_u8 # Parity/Overflow (bit 2)
  N  = 0x02_u8 # Subtract (bit 1)
  C  = 0x01_u8 # Carry (bit 0)

  # Pre-computed Sign, Zero, bits 5/3, and Parity flags indexed by byte value.
  # Parity is set when the number of 1-bits is even.
  SZ53P = begin
    table = StaticArray(UInt8, 256).new(0_u8)
    256.times do |i|
      v = i.to_u8
      f = v & (S | Y | X) # sign + undocumented bits come from value itself
      f |= Z if v == 0
      # parity: even number of set bits
      bits = v
      bits ^= bits >> 4
      bits ^= bits >> 2
      bits ^= bits >> 1
      f |= PV if (bits & 1) == 0
      table[i] = f
    end
    table
  end
end
