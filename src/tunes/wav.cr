# Writes 16-bit PCM WAV files.
module Tunes::WAV
  # *samples* holds one sample of each channel in turn (left, right, left ... for stereo).
  def self.write(io : IO, samples : Slice(Float32), sample_rate : Int32, channels : Int32 = 1) : Nil
    data_size = samples.size * 2
    io.write("RIFF".to_slice)
    io.write_bytes((36 + data_size).to_u32, IO::ByteFormat::LittleEndian)
    io.write("WAVEfmt ".to_slice)
    io.write_bytes(16_u32, IO::ByteFormat::LittleEndian) # size of the fmt chunk
    io.write_bytes(1_u16, IO::ByteFormat::LittleEndian)  # PCM
    io.write_bytes(channels.to_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(sample_rate.to_u32, IO::ByteFormat::LittleEndian)
    io.write_bytes((sample_rate * 2 * channels).to_u32, IO::ByteFormat::LittleEndian) # bytes per second
    io.write_bytes((2 * channels).to_u16, IO::ByteFormat::LittleEndian)               # bytes per frame
    io.write_bytes(16_u16, IO::ByteFormat::LittleEndian)                              # bits per sample
    io.write("data".to_slice)
    io.write_bytes(data_size.to_u32, IO::ByteFormat::LittleEndian)
    samples.each do |sample|
      io.write_bytes((sample.clamp(-1.0_f32, 1.0_f32) * 32767.0_f32).round.to_i16, IO::ByteFormat::LittleEndian)
    end
  end
end
