require "spec"
require "../../src/spectrum"

private def snap(frame_index : Int32) : Spectrum::Rzx::RzxRewindBuffer::Snapshot
  Spectrum::Rzx::RzxRewindBuffer::Snapshot.new(
    frame_index: frame_index,
    szx_bytes: Bytes.empty,
    ula_frame_boundary: 0_i64,
    cpu_tstates: 0_i64,
    m1_fetches: 0_u64,
    cpu_extras: Spectrum::Rzx::RzxRewindBuffer::CpuExtras.new(
      q: 0_u8, last_q: 0_u8,
      ei_pending: false, int_active: false, int_expire_t: 0_i64))
end

describe Spectrum::Rzx::RzxRewindBuffer do
  it "returns nil from nearest_at_or_before when empty" do
    buf = Spectrum::Rzx::RzxRewindBuffer.new
    buf.nearest_at_or_before(100).should be_nil
  end

  it "returns the rightmost snapshot whose frame_index <= target" do
    buf = Spectrum::Rzx::RzxRewindBuffer.new
    [0, 250, 500, 750, 1000].each { |idx| buf.push(snap(idx)) }

    buf.nearest_at_or_before(0).not_nil!.frame_index.should eq(0)
    buf.nearest_at_or_before(249).not_nil!.frame_index.should eq(0)
    buf.nearest_at_or_before(250).not_nil!.frame_index.should eq(250)
    buf.nearest_at_or_before(499).not_nil!.frame_index.should eq(250)
    buf.nearest_at_or_before(1000).not_nil!.frame_index.should eq(1000)
    buf.nearest_at_or_before(99999).not_nil!.frame_index.should eq(1000)
  end

  it "returns nil for targets before the first snapshot" do
    buf = Spectrum::Rzx::RzxRewindBuffer.new
    buf.push(snap(100))
    buf.nearest_at_or_before(50).should be_nil
    buf.nearest_at_or_before(99).should be_nil
    buf.nearest_at_or_before(100).not_nil!.frame_index.should eq(100)
  end

  it "clear empties the buffer" do
    buf = Spectrum::Rzx::RzxRewindBuffer.new
    buf.push(snap(0)); buf.push(snap(250))
    buf.size.should eq(2)
    buf.clear
    buf.size.should eq(0)
    buf.nearest_at_or_before(500).should be_nil
  end
end
