# One write of a value to an AY/YM register.
struct Tunes::Write
  # Chip clocks since the start of the song, at the song's chip clock.
  getter time : Int64
  # Which chip of the song (0 for the first or only one).
  getter chip : UInt8
  getter reg : UInt8
  getter value : UInt8

  def initialize(@time : Int64, @chip : UInt8, @reg : UInt8, @value : UInt8)
  end
end

# Called while a file that takes a while to read is being read (an AY file is run on a Z80), with the fraction
# done from 0.0 to 1.0. Returning false stops the reading with Tunes::Cancelled.
alias Tunes::Watch = Proc(Float64, Bool)

# Raised when the `Tunes::Watch` of a reading says to stop.
class Tunes::Cancelled < Exception
end

# A file that does not match its format.
class Tunes::FormatError < Exception
end
