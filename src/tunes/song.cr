# One line of what a file says about itself, for the player's info panel.
#
# *assumed* marks a value the file does not store: the loader filled it in with
# a default so the song can play, and the panel shows that it is a guess.
record Tunes::InfoItem, label : String, value : String, assumed : Bool = false

# A tune ready to play. Built by a format loader.
class Tunes::Song
  # Writes in time order (and in file order for equal times).
  getter writes : Array(Tunes::Write)
  # Input clock of the AY/YM chips, in Hz. The times of the writes use it.
  getter chip_clock_hz : Int32
  getter chip_count : Int32
  # Chip clocks to the end of the music.
  getter length_clocks : Int64
  # Chip clock of the point the music jumps back to at its end, or nil when it does not loop.
  getter loop_clocks : Int64?
  # Everything the file says, in the order to show it.
  getter info : Array(Tunes::InfoItem)
  # Changes of the Spectrum beeper, in time order: the chip clock of the change and whether the
  # output goes high. The output is low before the first change. Only AY files have them.
  getter beeper : Array({Int64, Bool})

  def initialize(@writes : Array(Tunes::Write), @chip_clock_hz : Int32, @chip_count : Int32,
                 @length_clocks : Int64, @info : Array(Tunes::InfoItem), @loop_clocks : Int64? = nil,
                 @beeper : Array({Int64, Bool}) = [] of {Int64, Bool})
  end

  def length_seconds : Float64
    @length_clocks.to_f64 / @chip_clock_hz
  end
end
