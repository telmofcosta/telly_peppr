# Tape-driven turbo: auto-enables Turbo when tape playback starts and
# disables it when playback ends (the "Fast tape loading" option).

class Gui::App
  private def auto_fast_load_tick(turbo : Bool) : Bool
    tape_playing = @emu.tape.try(&.playing?) || false
    if @panels.auto_fast_load? && !@prev_tape_playing && tape_playing && !turbo
      @panels.turbo = true
      turbo = true
    end
    if turbo && @prev_tape_playing && !tape_playing
      @panels.turbo = false
      turbo = false
    end
    @prev_tape_playing = tape_playing
    turbo
  end
end
