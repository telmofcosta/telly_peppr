module LHA
  # Reflected polynomial 0xA001, as used by LHA (the "CRC-16/ARC" variant).
  CRC16_TABLE = begin
    table = StaticArray(UInt16, 256).new(0_u16)
    256.times do |index|
      crc = index.to_u16
      8.times { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xA001_u16 : crc >> 1 }
      table[index] = crc
    end
    table
  end

  # CRC-16 of *data*, as LHA stores it for the uncompressed contents of an
  # entry: initial value 0 and no final XOR. Pass the previous result as *crc*
  # to continue over several chunks.
  def self.crc16(data : Bytes, crc : UInt16 = 0_u16) : UInt16
    data.each do |byte|
      crc = (crc >> 8) ^ CRC16_TABLE[(crc ^ byte) & 0xFF]
    end
    crc
  end
end
