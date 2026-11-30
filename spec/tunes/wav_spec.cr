require "spec"
require "../../src/tunes"

describe Tunes::WAV do
  it "writes the exact bytes of a mono 16-bit PCM file" do
    io = IO::Memory.new
    Tunes::WAV.write(io, Slice[0.0_f32, 1.0_f32, -1.0_f32, 2.0_f32], 44100)
    expected = Bytes[
      0x52, 0x49, 0x46, 0x46, 44, 0, 0, 0, # RIFF, 36 + 8 data bytes
      0x57, 0x41, 0x56, 0x45,              # WAVE
      0x66, 0x6D, 0x74, 0x20, 16, 0, 0, 0, # "fmt ", chunk size 16
      1, 0,                                # PCM
      1, 0,                                # mono
      0x44, 0xAC, 0, 0,                    # 44100 Hz
      0x88, 0x58, 0x01, 0,                 # 88200 bytes per second
      2, 0,                                # bytes per frame
      16, 0,                               # bits per sample
      0x64, 0x61, 0x74, 0x61, 8, 0, 0, 0,  # "data", 8 bytes
      0, 0,                                # 0.0
      0xFF, 0x7F,                          # 1.0 -> 32767
      0x01, 0x80,                          # -1.0 -> -32767
      0xFF, 0x7F,                          # 2.0 is clamped to 1.0
    ]
    io.to_slice.should eq(expected)
  end

  it "writes a stereo file with the channels in turn, and the sizes of two channels" do
    io = IO::Memory.new
    Tunes::WAV.write(io, Slice[1.0_f32, 0.0_f32], 44100, 2)
    bytes = io.to_slice
    bytes[22, 2].should eq(Bytes[2, 0])                # stereo
    bytes[28, 4].should eq(Bytes[0x10, 0xB1, 0x02, 0]) # 176400 bytes per second
    bytes[32, 2].should eq(Bytes[4, 0])                # bytes per frame
    bytes[40, 4].should eq(Bytes[4, 0, 0, 0])          # 4 data bytes
    bytes[44, 4].should eq(Bytes[0xFF, 0x7F, 0, 0])    # left 1.0, right 0.0
  end
end
