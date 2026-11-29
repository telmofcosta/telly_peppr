# Picks the format of a music file from its content and loads it.
module Tunes::Loader
  # File name endings of the formats it reads, for file lists.
  EXTENSIONS = [".psg", ".vtx", ".ym", ".vgm", ".vgz", ".ay", ".pt3", ".stc", ".pt2", ".sqt", ".asc", ".as0"]

  # *name* appears in the error message. Its ending is used only for an ASC module whose content
  # the ASC finder rejects: `.asc` is then read as Sound Master 1 and `.as0` as Sound Master 0, as
  # the reference player does for a file of that type (documentation/file_formats/ay_music/asc.md).
  # *song* is the number of the song to play (from 0) in a file that holds several.
  # *watch* is told how far a slow reading is, and can stop it (see `Tunes::Watch`); only AY files are slow.
  def self.parse(data : Bytes, name : String = "file", song : Int32? = nil, watch : Tunes::Watch? = nil) : Tunes::Song
    if data.size >= 4 && data[0, 4] == "PSG\x1A".to_slice
      Tunes::Formats::PSG.parse(data)
    elsif Tunes::Formats::AY.identifier?(data)
      Tunes::Formats::AY.parse(data, song, watch)
    elsif Tunes::Formats::VGM.identifier?(data)
      Tunes::Formats::VGM.parse(data)
    elsif Tunes::Formats::YM.identifier?(data) || LHA.archive?(data)
      Tunes::Formats::YM.parse(data)
    elsif Tunes::Formats::VTX.identifier?(data)
      Tunes::Formats::VTX.parse(data)
    elsif Tunes::Formats::PT3.identifier?(data)
      Tunes::Formats::PT3.parse(data)
    else
      old_tracker(data, name) || raise Tunes::FormatError.new("#{name}: not a supported music file")
    end
  end

  # The modules of the older trackers, in the reference player's order of detection.
  private def self.old_tracker(data : Bytes, name : String) : Tunes::Song?
    if Tunes::Formats::STC.identifier?(data)
      Tunes::Formats::STC.parse(data)
    elsif Tunes::Formats::ASC.identifier?(data)
      Tunes::Formats::ASC.parse(data)
    elsif Tunes::Formats::PT2.identifier?(data)
      Tunes::Formats::PT2.parse(data)
    elsif Tunes::Formats::SQT.identifier?(data)
      Tunes::Formats::SQT.parse(data)
    elsif name.downcase.ends_with?(".asc")
      Tunes::Formats::ASC.parse(data, 1)
    elsif name.downcase.ends_with?(".as0")
      Tunes::Formats::ASC.parse(data, 0)
    end
  end

  def self.load(path : String, song : Int32? = nil, watch : Tunes::Watch? = nil) : Tunes::Song
    parse(File.open(path, &.getb_to_end), File.basename(path), song, watch)
  end
end
