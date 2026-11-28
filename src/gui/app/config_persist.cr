# Configuration persistence: save user preferences.
#
# save_config captures the full window state (position, fullscreen, monitor,
# volume, speed, recent files, machine model) and persists it via Config::Settings.
# Called on every clean shutdown. hydrate_panels_from_config loads saved state
# into the panels at startup.

class Gui::App
  private def hydrate_panels_from_config : Nil
    @panels.volume = @config.volume.clamp(0, 100)
    min_pct = Spectrum::Audio::SpeedStrategy::MIN_SPEED_PCT
    @panels.target_speed_pct = @config.target_speed_pct.clamp(min_pct, 10_000.0_f32)
    @panels.border_mode = @config.border_mode
    @panels.gigascreen_mode = @config.gigascreen_mode
    @panels.audio_speed_mode = Spectrum::Audio::SpeedMode.from_persisted(@config.audio_speed_mode)
    @panels.browser_dir = @config.last_directory if File.directory?(@config.last_directory)
    @panels.recent_files = @config.recent_files.reject(&.empty?)
    @panels.save_format = case @config.save_format
                          when "z80" then :z80
                          when "sna" then :sna
                          else            :szx
                          end
    @panels.auto_switch_machine = @config.auto_switch_machine?
    @panels.spec256_colour = @config.spec256_colour?
    @panels.ulax_colour = @config.ulax_colour?
    @panels.record_on_start = @config.record_on_start?
    @panels.record_on_reset = @config.record_on_reset?
    @panels.record_on_tape_end = @config.record_on_tape_end?
    @panels.record_on_take_control = @config.record_on_take_control?
    @panels.rewind_key = @config.rewind_key
  end

  private def save_config : Nil
    mon = monitor_for_window_center
    key = monitor_key(mon)

    if @fullscreen
      x, y, w, h = @windowed_x, @windowed_y, @windowed_w, @windowed_h
    else
      gx = 0
      gy = 0
      gw = 0
      gh = 0
      LibGLFW.get_window_pos(@window, pointerof(gx), pointerof(gy))
      LibGLFW.get_window_size(@window, pointerof(gw), pointerof(gh))
      x, y, w, h = gx, gy, gw, gh
    end

    @config.machine = @emu.model
    @config.volume = @panels.volume
    @config.target_speed_pct = @panels.target_speed_pct
    @config.border_mode = @panels.border_mode
    @config.gigascreen_mode = @panels.gigascreen_mode
    @config.audio_speed_mode = @panels.audio_speed_mode.persisted_name
    @config.last_directory = @panels.browser_dir
    @config.fullscreen = @fullscreen
    @config.last_monitor = key
    @config.monitors[key] = Config::Settings::MonitorGeom.new(x, y, w, h)
    @config.recent_files = @panels.recent_files
    @config.save_format = @panels.save_format.to_s
    @config.auto_switch_machine = @panels.auto_switch_machine?
    @config.spec256_colour = @panels.spec256_colour?
    @config.ulax_colour = @panels.ulax_colour?
    @config.record_on_start = @panels.record_on_start?
    @config.record_on_reset = @panels.record_on_reset?
    @config.record_on_tape_end = @panels.record_on_tape_end?
    @config.record_on_take_control = @panels.record_on_take_control?
    @config.rewind_key = @panels.rewind_key
    @config.last_media = @active_source || ""
    @config.save
  rescue ex
    STDERR.puts "Failed to save config: #{ex.message}"
  end
end
