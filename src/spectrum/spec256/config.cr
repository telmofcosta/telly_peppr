# Spec256 .CFG colour-mixing settings.
#
# Plain `Key=Value` text, one per line. Only the keys that change how a pixel
# looks are read; unknown keys, and lines containing ':' (background probes),
# are ignored. See documentation/file_formats/spec256.md.
struct Spectrum::Spec256::Config
  getter up_colors_mixed : Int32
  getter down_colors_mixed : Int32
  getter? use_bright_in_mix : Bool
  getter? up_mix_paper : Bool
  getter? down_mix_paper : Bool
  getter? bk_over_ff : Bool
  getter gfx_reader : String?
  getter? gfx_private_bcde : Bool

  # Defaults are those of a game with no .CFG: the top 64 indices mixed.
  def initialize(@up_colors_mixed = 64, @down_colors_mixed = 0, @use_bright_in_mix = false,
                 @up_mix_paper = false, @down_mix_paper = false, @bk_over_ff = false,
                 @gfx_reader : String? = nil, @gfx_private_bcde = false)
  end

  def self.parse(text : String) : Config
    values = {} of String => Int32
    words = {} of String => String
    text.each_line do |line|
      line = line.strip
      next if line.empty? || line.starts_with?('#') || line.includes?(':')
      key, sep, value = line.partition('=')
      next if sep.empty?
      if n = value.strip.to_i?
        values[key.strip] = n
      else
        words[key.strip] = value.strip
      end
    end

    new(
      up_colors_mixed: values.fetch("UpColorsMixed", 64),
      down_colors_mixed: values.fetch("DownColorsMixed", 0),
      use_bright_in_mix: values.fetch("UseBrightInMix", 0) != 0,
      up_mix_paper: values.fetch("UpMixPaper", 0) != 0,
      down_mix_paper: values.fetch("DownMixPaper", 0) != 0,
      bk_over_ff: values.fetch("BkOverFF", 0) != 0,
      gfx_reader: words["GFXReader"]?,
      gfx_private_bcde: values.fetch("GFXPrivateBCDE", 0) == 1,
    )
  end

  def self.load(path : String) : Config
    parse(File.read(path, encoding: "ISO-8859-1"))
  end
end
