# One scope for each channel of each chip, three to a row, when the song writes to
# the AY, and one scope the full width for the beeper when the song has beeper
# changes. A checkbox lets a channel be heard, and a slider puts it between the
# speakers (Tunes::Player::PAN_GAINS). Each trace is what the channel plays, as it
# is being heard.
class TunesGui::Scopes
  SHOWN_SAMPLES  =   1024
  SEARCH_SAMPLES =    512
  CELL_HEIGHT    = 64_f32
  GAP            =  8_f32
  LABELS         = {"A", "B", "C"}
  PAN_SLIDER_W   = 140_f32
  # The row of a cell with the label, the checkbox and the slider, above the trace.
  CONTROLS_H = 24_f32

  # The loudest a channel gets, so a full-volume channel fills the scope.
  FULL_SCALE = Spectrum::Audio::AY::CHANNEL_VOLUME

  # The beeper swings between these, before its high-pass filter.
  BEEPER_SCALE = Tunes::Player::BEEPER_VOLUME

  getter history : Tunes::ScopeHistory
  # Chips of the song: the beeper's samples come after theirs in the history.
  @chips : Int32
  # Rows of AY scopes shown: none when the song never writes to the AY.
  @ay_rows : Int32
  @beeper : Bool

  def initialize(song : Tunes::Song)
    @chips = song.chip_count
    @ay_rows = song.writes.empty? ? 0 : song.chip_count
    @beeper = !song.beeper.empty?
    @history = Tunes::ScopeHistory.new(@chips * 3 + (@beeper ? 1 : 0))
  end

  def height : Float32
    (@ay_rows + (@beeper ? 1 : 0)) * (px(CELL_HEIGHT) + px(GAP))
  end

  # *behind* is how many samples the speakers are behind what was last rendered.
  def draw(player : Tunes::Player, behind : Int32, width : Float32) : Nil
    origin = LibImGui.get_cursor_screen_pos
    start_x = LibImGui.get_cursor_pos_x
    start_y = LibImGui.get_cursor_pos_y
    list = LibImGui.get_window_draw_list
    gap = px(GAP)
    cell_h = px(CELL_HEIGHT)
    controls_h = px(CONTROLS_H)
    cell_w = (width - 2 * gap) / 3
    @ay_rows.times do |chip|
      3.times do |channel|
        dx = channel * (cell_w + gap)
        dy = chip * (cell_h + gap)
        LibImGui.set_cursor_pos_x(start_x + dx)
        LibImGui.set_cursor_pos_y(start_y + dy)
        draw_controls(player, chip, channel, start_x + dx + cell_w)
        draw_trace(list, player, chip, channel, behind, origin.x + dx, origin.y + dy + controls_h, cell_w,
          cell_h - controls_h)
      end
    end
    if @beeper
      dy = @ay_rows * (cell_h + gap)
      LibImGui.set_cursor_pos_x(start_x)
      LibImGui.set_cursor_pos_y(start_y + dy)
      draw_beeper_controls(player, start_x + width)
      draw_beeper_trace(list, player, behind, origin.x, origin.y + dy + controls_h, width, cell_h - controls_h)
    end
    LibImGui.set_cursor_pos_x(start_x)
    LibImGui.set_cursor_pos_y(start_y + height)
  end

  private def draw_controls(player : Tunes::Player, chip : Int32, channel : Int32, right : Float32) : Nil
    heard, position = controls("#{chip + 1}#{LABELS[channel]}", "#{chip}#{channel}",
      player.channel_enabled?(chip, channel), player.pan(chip, channel), right)
    player.set_channel(chip, channel, heard)
    player.set_pan(chip, channel, position)
  end

  private def draw_trace(list : Void*, player : Tunes::Player, chip : Int32, channel : Int32, behind : Int32,
                         left : Float32, top : Float32, width : Float32, height : Float32) : Nil
    red, green, blue = TunesGui::PianoRoll::CHANNEL_COLORS[(chip * 3 + channel) % 6]
    color = player.channel_enabled?(chip, channel) ? pack(red, green, blue, 255) : pack(100, 100, 100, 255)
    samples = @history.triggered(chip * 3 + channel, behind, SHOWN_SAMPLES, SEARCH_SAMPLES)
    plot(list, samples, color, left, top, width, height) { |sample| sample / FULL_SCALE }
  end

  private def draw_beeper_controls(player : Tunes::Player, right : Float32) : Nil
    heard, position = controls("Beeper", "beeper", player.beeper_enabled?, player.beeper_pan, right)
    player.beeper_enabled = heard
    player.beeper_pan = position
  end

  # A label, a checkbox (checked: heard) and a slider of the position between the speakers, up to
  # *right* (window x). Returns the checkbox and the slider as they are after this frame.
  private def controls(label : String, id : String, heard : Bool, position : Int32, right : Float32) : {Bool, Int32}
    LibImGui.text(label.to_unsafe, nil)
    LibImGui.same_line(0_f32, px(8_f32))
    LibImGui.checkbox("##heard#{id}".to_unsafe, pointerof(heard))
    LibImGui.same_line(0_f32, px(8_f32))
    LibImGui.set_next_item_width({right - LibImGui.get_cursor_pos_x, px(PAN_SLIDER_W)}.min)
    left_gain, right_gain = Tunes::Player::PAN_GAINS[position - 1]
    text = "L #{(left_gain * 100).to_i}  R #{(right_gain * 100).to_i}"
    positions = Tunes::Player::PAN_GAINS.size
    LibImGui.slider_int("##pan#{id}".to_unsafe, pointerof(position), 1, positions, text.to_unsafe, 0)
    {heard, position}
  end

  private def draw_beeper_trace(list : Void*, player : Tunes::Player, behind : Int32, left : Float32, top : Float32,
                                width : Float32, height : Float32) : Nil
    red, green, blue = TunesGui::PianoRoll::BEEPER_COLOR
    color = player.beeper_enabled? ? pack(red, green, blue, 255) : pack(100, 100, 100, 255)
    samples = @history.triggered(@chips * 3, behind, SHOWN_SAMPLES, SEARCH_SAMPLES)
    plot(list, samples, color, left, top, width, height) { |sample| (sample + BEEPER_SCALE) / (2 * BEEPER_SCALE) }
  end

  # Draws *samples* on a dark cell; the block gives each sample's height, from 0.0 (bottom) to 1.0 (top).
  private def plot(list : Void*, samples : Slice(Float32), color : UInt32, left : Float32, top : Float32,
                   width : Float32, height : Float32, & : Float32 -> Float32) : Nil
    LibImGui.draw_list_add_rect_filled(list, LibImGui::ImVec2.new(x: left, y: top),
      LibImGui::ImVec2.new(x: left + width, y: top + height), 0xFF18141A_u32, px(2_f32), 0)
    bottom = top + height - px(2_f32)
    span = height - px(4_f32)
    previous = nil
    samples.size.times do |index|
      next unless index % 2 == 0
      level = (yield samples[index]).clamp(0.0_f32, 1.0_f32)
      point = LibImGui::ImVec2.new(x: left + index.to_f32 / (samples.size - 1) * width, y: bottom - level * span)
      LibImGui.draw_list_add_line(list, previous, point, color, 1_f32, 0) if previous
      previous = point
    end
  end

  private def px(size : Float32) : Float32
    Gui::UiScale.px(size)
  end

  private def pack(red : Int32, green : Int32, blue : Int32, alpha : Int32) : UInt32
    (alpha.to_u32 << 24) | (blue.to_u32 << 16) | (green.to_u32 << 8) | red.to_u32
  end
end
