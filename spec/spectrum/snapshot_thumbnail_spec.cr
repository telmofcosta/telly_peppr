require "spec"
require "../../src/spectrum"

describe Spectrum::Snapshot::Thumbnail do
  describe ".extract_screen" do
    it "decodes a non-black 256x192 RGB screen from a real SZX" do
      rgb = Spectrum::Snapshot::Thumbnail.extract_screen("assets/tests/flower/flower.szx")

      rgb.should_not be_nil
      rgb = rgb.not_nil!
      rgb.size.should eq(256 * 192 * 3)
      rgb.any? { |byte| byte != 0 }.should be_true
    end

    it "decodes a Z80 screen identically to the matching SZX" do
      szx = Spectrum::Snapshot::Thumbnail.extract_screen("assets/tests/flower/flower.szx")
      z80 = Spectrum::Snapshot::Thumbnail.extract_screen("assets/tests/flower/flower.z80")

      z80.should_not be_nil
      z80.not_nil!.size.should eq(256 * 192 * 3)
      z80.should eq(szx)
    end

    it "returns nil for a missing file" do
      Spectrum::Snapshot::Thumbnail.extract_screen("does/not/exist.szx").should be_nil
    end

    it "returns nil for a non-SZX buffer" do
      Spectrum::Snapshot::Thumbnail.extract_szx("not an szx".to_slice).should be_nil
    end
  end
end
