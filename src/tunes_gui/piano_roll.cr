# Falling notes over a piano keyboard: each note comes down its key's column and
# is at the keyboard while it sounds. Noise has its own lane on the right.
#
# A note shorter than HOLD_SECONDS is drawn that long, so one frame of a fast
# arpeggio can still be seen; what is heard is not changed.
class TunesGui::PianoRoll
  LOOK_AHEAD_SECONDS =  2.5
  HOLD_SECONDS       = 0.08

  KEYBOARD_HEIGHT = 56_f32
  NOISE_LANE_W    = 96_f32
  NOISE_PERIODS   =     31
  MIN_NOTE_H      =  3_f32

  # Pitches shown, as MIDI note numbers: a song's range is kept inside these.
  LOWEST_KEY  =  24
  HIGHEST_KEY = 108

  # One colour for each channel of two chips (chip 0 A B C, then chip 1 A B C), as red, green, blue.
  CHANNEL_COLORS = [
    {240, 90, 90}, {90, 200, 110}, {90, 150, 245},
    {245, 190, 70}, {190, 110, 235}, {70, 215, 215},
  ]

  # The beeper, apart from the channels of the AY chips.
  BEEPER_COLOR = {235, 235, 235}

  BLACK_KEYS = {1, 3, 6, 8, 10}

  @notes : Array(Tunes::Notes::Note)
  @index : Tunes::Notes::Index
  @clock_hz : Int32
  @hold : Int64
  @look : Int64
  @lowest : Int32
  @highest : Int32

  def initialize(song : Tunes::Song)
    @clock_hz = song.chip_clock_hz
    @notes = Tunes::Notes.extract(song)
    @hold = (HOLD_SECONDS * @clock_hz).to_i64
    @look = (LOOK_AHEAD_SECONDS * @clock_hz).to_i64
    @index = Tunes::Notes::Index.new(@notes, @hold)
    @lowest, @highest = key_range
  end

  # Whole octaves from C that hold the pitched notes, at least three.
  private def key_range : {Int32, Int32}
    pitches = @notes.reject(&.kind.noise?).map(&.midi.round.to_i).select { |pitch| LOWEST_KEY <= pitch <= HIGHEST_KEY }
    return {48, 83} if pitches.empty?
    low = pitches.min // 12 * 12
    high = pitches.max // 12 * 12 + 11
    high = low + 35 if high - low < 35
    {low, {high, HIGHEST_KEY + 3}.min}
  end

  def draw(time : Int64, size : LibImGui::ImVec2) : Nil
    origin = LibImGui.get_cursor_screen_pos
    LibImGui.dummy(size)
    list = LibImGui.get_window_draw_list
    keys = @highest - @lowest + 1
    lane_w = px(NOISE_LANE_W)
    lane_x = origin.x + size.x - lane_w
    key_w = (lane_x - origin.x - px(6_f32)) / keys
    line_y = origin.y + size.y - px(KEYBOARD_HEIGHT)
    roll_h = line_y - origin.y
    min_note_h = px(MIN_NOTE_H)
    noise_w = px(8_f32)

    fill(list, origin.x, origin.y, origin.x + size.x, line_y, rgba(20, 20, 24))
    draw_octave_lines(list, origin.x, key_w, origin.y, line_y)
    fill(list, lane_x - px(3_f32), origin.y, lane_x - px(3_f32) + 1_f32, line_y, rgba(70, 70, 80))

    lit = Array(UInt32?).new(keys, nil)
    @index.each_between(time, time + @look) do |note|
      color = color_of(note)
      stop = note.shown_stop(@hold)
      bottom = line_y - ((note.start - time).clamp(0_i64, @look).to_f32 / @look) * roll_h
      top = line_y - ((stop - time).clamp(0_i64, @look).to_f32 / @look) * roll_h
      top = bottom - min_note_h if bottom - top < min_note_h
      if note.kind.noise?
        higher = NOISE_PERIODS - (note.divisor // 16).clamp(1, NOISE_PERIODS)
        x = lane_x + higher.to_f32 / NOISE_PERIODS * (lane_w - noise_w)
        fill(list, x, top, x + noise_w, bottom, color, 1_f32)
      else
        column = (note.midi.round.to_i - @lowest).clamp(0, keys - 1)
        x = origin.x + column * key_w
        fill(list, x, top, x + key_w - 1_f32, bottom, color, px(2_f32))
        outline(list, x, top, x + key_w - 1_f32, bottom) if note.kind.buzzer?
        lit[column] = color if note.start <= time && time < stop
      end
    end

    draw_keyboard(list, origin.x, line_y, key_w, lit, origin.y + size.y)
    LibImGui.draw_list_add_line(list, LibImGui::ImVec2.new(x: origin.x, y: line_y),
      LibImGui::ImVec2.new(x: lane_x - px(3_f32), y: line_y), rgba(230, 230, 230), 1_f32, 0)
  end

  private def draw_octave_lines(list : Void*, left : Float32, key_w : Float32, top : Float32, bottom : Float32) : Nil
    (@highest - @lowest + 1).times do |column|
      next unless (@lowest + column) % 12 == 0
      x = left + column * key_w
      fill(list, x, top, x + 1_f32, bottom, rgba(48, 48, 56))
    end
  end

  private def draw_keyboard(list : Void*, left : Float32, top : Float32, key_w : Float32, lit : Array(UInt32?),
                            bottom : Float32) : Nil
    black_bottom = top + (bottom - top) * 0.6_f32
    lit.size.times do |column|
      x = left + column * key_w
      black = BLACK_KEYS.includes?((@lowest + column) % 12)
      fill(list, x, top, x + key_w, bottom, rgba(225, 225, 225)) unless black
      fill(list, x, top, x + 1_f32, bottom, rgba(90, 90, 90)) unless black
    end
    lit.size.times do |column|
      x = left + column * key_w
      black = BLACK_KEYS.includes?((@lowest + column) % 12)
      glow = lit[column]
      if black
        fill(list, x, top, x + key_w, black_bottom, glow || rgba(25, 25, 25))
      elsif glow
        fill(list, x + 1_f32, top, x + key_w - 1_f32, bottom - 2_f32, glow)
      end
    end
  end

  private def color_of(note : Tunes::Notes::Note) : UInt32
    red, green, blue = if note.kind.beeper?
                         BEEPER_COLOR
                       else
                         CHANNEL_COLORS[(note.chip * 3 + note.channel) % CHANNEL_COLORS.size]
                       end
    rgba(red, green, blue, (255 * (0.4 + 0.6 * note.volume)).to_i)
  end

  # ImGui packs colours as alpha, blue, green, red from the top byte down.
  private def rgba(red : Int32, green : Int32, blue : Int32, alpha : Int32 = 255) : UInt32
    (alpha.to_u32 << 24) | (blue.to_u32 << 16) | (green.to_u32 << 8) | red.to_u32
  end

  private def px(size : Float32) : Float32
    Gui::UiScale.px(size)
  end

  private def fill(list : Void*, left : Float32, top : Float32, right : Float32, bottom : Float32, color : UInt32,
                   rounding : Float32 = 0_f32) : Nil
    LibImGui.draw_list_add_rect_filled(list, LibImGui::ImVec2.new(x: left, y: top),
      LibImGui::ImVec2.new(x: right, y: bottom), color, rounding, 0)
  end

  private def outline(list : Void*, left : Float32, top : Float32, right : Float32, bottom : Float32) : Nil
    white = rgba(255, 255, 255, 230)
    line(list, left, top, right, top, white)
    line(list, right, top, right, bottom, white)
    line(list, right, bottom, left, bottom, white)
    line(list, left, bottom, left, top, white)
  end

  private def line(list : Void*, x1 : Float32, y1 : Float32, x2 : Float32, y2 : Float32, color : UInt32) : Nil
    LibImGui.draw_list_add_line(list, LibImGui::ImVec2.new(x: x1, y: y1), LibImGui::ImVec2.new(x: x2, y: y2), color,
      1_f32, 0)
  end
end
