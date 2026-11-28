# One scope for each channel of each chip, three to a row, with buttons to mute a
# channel (M) or to hear only that channel (S). Each trace is what the channel
# plays, as it is being heard.
class TunesGui::Scopes
  SHOWN_SAMPLES  =   1024
  SEARCH_SAMPLES =    512
  CELL_HEIGHT    = 64_f32
  GAP            =  8_f32
  LABELS         = {"A", "B", "C"}

  # The loudest a channel gets, so a full-volume channel fills the scope.
  FULL_SCALE = Spectrum::Audio::AY::CHANNEL_VOLUME

  getter history : Tunes::ScopeHistory
  @chips : Int32

  def initialize(@chips : Int32)
    @history = Tunes::ScopeHistory.new(@chips * 3)
  end

  def height : Float32
    @chips * (CELL_HEIGHT + GAP)
  end

  # *behind* is how many samples the speakers are behind what was last rendered.
  def draw(player : Tunes::Player, behind : Int32, width : Float32) : Nil
    origin = LibImGui.get_cursor_screen_pos
    start_x = LibImGui.get_cursor_pos_x
    start_y = LibImGui.get_cursor_pos_y
    list = LibImGui.get_window_draw_list
    cell_w = (width - 2 * GAP) / 3
    @chips.times do |chip|
      3.times do |channel|
        dx = channel * (cell_w + GAP)
        dy = chip * (CELL_HEIGHT + GAP)
        LibImGui.set_cursor_pos_x(start_x + dx)
        LibImGui.set_cursor_pos_y(start_y + dy)
        draw_controls(player, chip, channel)
        draw_trace(list, player, chip, channel, behind, origin.x + dx, origin.y + dy + 24_f32, cell_w,
          CELL_HEIGHT - 24_f32)
      end
    end
    LibImGui.set_cursor_pos_x(start_x)
    LibImGui.set_cursor_pos_y(start_y + height)
  end

  private def draw_controls(player : Tunes::Player, chip : Int32, channel : Int32) : Nil
    size = LibImGui::ImVec2.new(x: 0_f32, y: 0_f32)
    audible = player.channel_enabled?(chip, channel)
    LibImGui.text("#{chip + 1}#{LABELS[channel]}".to_unsafe, nil)
    LibImGui.same_line(0_f32, 8_f32)
    if LibImGui.button("#{audible ? "M" : "m"}##mute#{chip}#{channel}".to_unsafe, size)
      player.set_channel(chip, channel, !audible)
    end
    LibImGui.same_line(0_f32, 4_f32)
    if LibImGui.button("S##solo#{chip}#{channel}".to_unsafe, size)
      player.solo(chip, channel)
    end
  end

  private def draw_trace(list : Void*, player : Tunes::Player, chip : Int32, channel : Int32, behind : Int32,
                         left : Float32, top : Float32, width : Float32, height : Float32) : Nil
    audible = player.channel_enabled?(chip, channel)
    LibImGui.draw_list_add_rect_filled(list, LibImGui::ImVec2.new(x: left, y: top),
      LibImGui::ImVec2.new(x: left + width, y: top + height), 0xFF18141A_u32, 2_f32, 0)
    red, green, blue = TunesGui::PianoRoll::CHANNEL_COLORS[(chip * 3 + channel) % 6]
    color = audible ? pack(red, green, blue, 255) : pack(100, 100, 100, 255)
    samples = @history.triggered(chip * 3 + channel, behind, SHOWN_SAMPLES, SEARCH_SAMPLES)
    bottom = top + height - 2_f32
    span = height - 4_f32
    previous = nil
    samples.size.times do |index|
      next unless index % 2 == 0
      point = LibImGui::ImVec2.new(x: left + index.to_f32 / (samples.size - 1) * width,
        y: bottom - (samples[index] / FULL_SCALE).clamp(0.0_f32, 1.0_f32) * span)
      LibImGui.draw_list_add_line(list, previous, point, color, 1_f32, 0) if previous
      previous = point
    end
  end

  private def pack(red : Int32, green : Int32, blue : Int32, alpha : Int32) : UInt32
    (alpha.to_u32 << 24) | (blue.to_u32 << 16) | (green.to_u32 << 8) | red.to_u32
  end
end
