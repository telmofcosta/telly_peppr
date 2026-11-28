# The latest samples of every channel, kept so a scope can draw what is being
# heard: the player runs ahead of the speakers by what is still queued, so the
# scope looks back by that much.
class Tunes::ScopeHistory
  @channels : Array(Slice(Float32))
  @capacity : Int32
  @written = 0_i64

  def initialize(channels : Int32, @capacity : Int32 = 16384)
    @channels = Array.new(channels) { Slice(Float32).new(@capacity, 0.0_f32) }
  end

  # Samples recorded so far.
  getter written : Int64

  # Adds the next *count* samples of every channel, one slice for each in *taps*.
  def push(taps : Array(Slice(Float32)), count : Int32) : Nil
    @channels.each_with_index do |ring, channel|
      count.times do |offset|
        ring[((@written + offset) % @capacity).to_i] = taps[channel][offset]
      end
    end
    @written += count
  end

  # *length* samples of a channel that end *behind* samples before the newest one. What was never
  # recorded, or is older than the capacity, reads as 0.
  def window(channel : Int32, behind : Int32, length : Int32) : Slice(Float32)
    ring = @channels[channel]
    last = @written - 1 - behind
    Slice(Float32).new(length) do |index|
      at = last - (length - 1 - index)
      at >= 0 && at > @written - 1 - @capacity ? ring[(at % @capacity).to_i] : 0.0_f32
    end
  end

  # Like `window`, but starts at the first rising crossing of the middle level within *search*
  # samples, so a steady tone is drawn in the same place from one picture to the next. A flat
  # signal, or one with no crossing, starts at the first sample.
  def triggered(channel : Int32, behind : Int32, length : Int32, search : Int32) : Slice(Float32)
    raw = window(channel, behind, length + search)
    low, high = raw.minmax
    level = (low + high) / 2
    start = (0...search).find { |index| raw[index] < level && raw[index + 1] >= level } || 0
    raw[start, length]
  end
end
