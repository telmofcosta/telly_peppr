# Audio reconciliation strategy used when the emulator runs at a target speed != 100 %.
#
# Pure DSP side: this file owns the variant set, the on-disk name (stable for
# Config::Settings round-trip), and the legacy-token parser. GUI presentation strings (label,
# tooltip) live in `Gui::Strings::AudioSpeed` so a headless host can use the enum without
# inheriting English copy. The dispatch in `Gui::AudioPipeline` also `case ... in`s over this
# enum - the compiler refuses to build when a new variant is missed in any consumer.
enum Spectrum::Audio::SpeedMode
  # Pitch is preserved; entire emulator frames of audio are dropped above 100 % and silence gaps
  # appear below 100 %. Current default.
  DropFrames

  # Fuse-style. The mixer is driven with a scaled clock so every emulator frame contributes
  # audio - pitch shifts proportionally with target speed.
  RateCompress

  # MAME-style. Mixer runs at the real clock; output is linearly resampled to a rate scaled by
  # speed_pct. Pitch shifts with speed.
  ResampleLinear

  # WSOLA time-stretch. Pitch preserved at any speed at the cost of CPU and transient smearing.
  Wsola

  # Stable persistence string. Existing config files written before the enum existed used these
  # exact tokens, so the on-disk format is unchanged.
  def persisted_name : String
    case self
    in .drop_frames?     then "drop_frames"
    in .rate_compress?   then "rate_compress"
    in .resample_linear? then "resample_linear"
    in .wsola?           then "wsola"
    end
  end

  # Parses a persisted name back to an enum value. Unknown / legacy tokens fall back to
  # DropFrames so a malformed config file degrades gracefully.
  def self.from_persisted(name : String) : self
    each do |mode|
      return mode if mode.persisted_name == name
    end
    DropFrames
  end
end
