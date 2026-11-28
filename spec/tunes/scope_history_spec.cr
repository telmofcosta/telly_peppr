require "spec"
require "../../src/tunes"

private def ramp(from : Int32, count : Int32) : Slice(Float32)
  Slice(Float32).new(count) { |index| (from + index).to_f32 }
end

describe Tunes::ScopeHistory do
  it "gives the samples that end where asked, oldest first" do
    history = Tunes::ScopeHistory.new(2, 16)
    history.push([ramp(0, 10), ramp(100, 10)], 10)
    history.window(0, 0, 4).to_a.should eq([6.0_f32, 7.0_f32, 8.0_f32, 9.0_f32])
    history.window(1, 3, 2).to_a.should eq([105.0_f32, 106.0_f32])
  end

  it "joins pushes and keeps only the latest samples once the capacity is passed" do
    history = Tunes::ScopeHistory.new(1, 8)
    history.push([ramp(0, 6)], 6)
    history.push([ramp(6, 6)], 6)
    history.written.should eq(12)
    history.window(0, 0, 8).to_a.should eq((4..11).map(&.to_f32))
  end

  it "reads what was not recorded, or is older than the capacity, as 0" do
    history = Tunes::ScopeHistory.new(1, 8)
    history.push([ramp(1, 3)], 3)
    history.window(0, 0, 5).to_a.should eq([0.0_f32, 0.0_f32, 1.0_f32, 2.0_f32, 3.0_f32])
    history.push([ramp(4, 12)], 12)
    history.window(0, 0, 10).to_a.should eq([0.0_f32, 0.0_f32] + (8..15).map(&.to_f32))
  end

  it "starts a steady tone at the same phase whatever the position" do
    # A square wave of period 10: low for 5 samples, high for 5.
    wave = Slice(Float32).new(200) { |index| index % 10 < 5 ? 0.0_f32 : 1.0_f32 }
    history = Tunes::ScopeHistory.new(1, 256)
    history.push([wave], 200)
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9].each do |behind|
      shown = history.triggered(0, behind, 20, 12)
      shown.size.should eq(20)
      shown[0].should eq(0.0_f32)
      shown[1..5].to_a.should eq(Array.new(5, 1.0_f32))
      shown[6].should eq(0.0_f32)
    end
  end

  it "starts at the first sample for a flat signal" do
    history = Tunes::ScopeHistory.new(1, 64)
    history.push([Slice(Float32).new(40, 0.5_f32)], 40)
    history.triggered(0, 0, 10, 10).to_a.should eq(Array.new(10, 0.5_f32))
  end

  it "starts at the first sample when the signal only falls" do
    history = Tunes::ScopeHistory.new(1, 64)
    history.push([Slice(Float32).new(40) { |index| 40.0_f32 - index }], 40)
    history.triggered(0, 0, 10, 10).to_a.should eq((11..20).to_a.reverse.map(&.to_f32))
  end
end
