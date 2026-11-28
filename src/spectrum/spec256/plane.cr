# Colour is carried as eight "planes": a 64-bit word per byte of data, where
# plane p (bits 8p..8p+7) holds bit p of the palette index of each of the
# byte's eight pixels. The pixel at bit b of the byte has index
# sum(((plane_p >> b) & 1) << p). A byte with no colour of its own has every
# plane equal to the byte, so its set pixels have index 0xFF (the ordinary
# Spectrum pixel) and its clear pixels index 0.
module Spectrum::Spec256::Plane
  PLANES = 8

  # Every plane equal to `byte`.
  def self.replicate(byte : UInt8) : UInt64
    byte.to_u64 * 0x0101010101010101_u64
  end

  def self.extract(word : UInt64, plane : Int) : UInt8
    ((word >> (8 * plane)) & 0xFF).to_u8
  end

  # Palette index of pixel bit `bit` (0 = rightmost) of `word`.
  def self.index(word : UInt64, bit : Int) : UInt8
    index = 0_u8
    PLANES.times do |plane|
      index |= (((word >> (8 * plane + bit)) & 1).to_u8 << plane)
    end
    index
  end

  # The planes of eight pixel indices, `group[b]` being pixel bit b (the order
  # of a .GFX group).
  def self.from_group(group : Bytes) : UInt64
    word = 0_u64
    PLANES.times do |plane|
      8.times do |bit|
        word |= (((group[bit] >> plane) & 1).to_u64 << (8 * plane + bit))
      end
    end
    word
  end
end
