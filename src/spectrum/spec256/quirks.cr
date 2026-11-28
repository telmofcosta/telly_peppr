# Per-game adjustments the game files do not carry. They come from the game
# table of the MiSTer core (SPEC256_MISTER tools/spec256_games.ini), keyed by
# the lower-case name of the files (without extension).
module Spectrum::Spec256::Quirks
  # Palette indices that become 0 (so the background shows) on paper pixels,
  # i.e. pixels whose bit is clear in the real memory.
  TRANSPARENT_PAPER = {
    "brucelee256" => [0x07_u8],
  }

  def self.transparent_paper(stem : String) : Array(UInt8)
    TRANSPARENT_PAPER.fetch(stem.downcase, [] of UInt8)
  end
end
