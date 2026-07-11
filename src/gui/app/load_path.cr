# File loading and save-state path dispatch.
#
# load_path is the single entry point for all file loads (browser, drag-and-drop,
# recent files, CLI). save_state_path dispatches to the right format handler.

class Gui::App
  # Single load entry point for browser-confirmed paths and drag-and-drop paths. Detects machine
  # mismatch up front and opens the confirm popup (or auto-switches if the user opted into that
  # setting); on success promotes the path to the head of the recent-files list and marks the file
  # as the active source for quick-save slot scoping.
  private def load_path(path : String) : Nil
    if match = Spectrum::Snapshot::Detect.detect(path)
      unless match.compatible?(@emu.model)
        if @config.auto_switch_machine?
          @panels.queue_machine_switch_and_load(match.default, path)
        else
          @panels.open_machine_mismatch_popup(path, match.default)
        end
        return
      end
    end
    @emu.load_file(path)
    abs = File.expand_path(path)
    @config.push_recent(abs)
    @panels.recent_files = @config.recent_files
    @active_source = abs
  rescue ex
    STDERR.puts "Failed to load #{path}: #{ex.message}"
    @panels.flash_status(Gui::Strings::Status::LOAD_FAILED_FMT % {File.basename(path), ex.message})
  end

  # Single save entry point. Dispatches to the right Api::TellyPeppr method based on the panel's
  # selected save format - the extension on `path` is already aligned with the format by
  # draw_browser_save_controls.
  private def save_state_path(path : String) : Nil
    case @panels.save_format
    when :z80 then @emu.save_z80(path)
    when :sna then @emu.save_sna(path)
    else           @emu.save_state(path)
    end
  rescue ex
    STDERR.puts "Failed to save state to #{path}: #{ex.message}"
  end

  # Write the active RZX recording to `path`. Capture continues afterwards;
  # the flash confirms the write so the user knows it's safe to keep playing.
  private def save_recording_path(path : String) : Nil
    if @emu.save_recording(path)
      @panels.flash_status(File.basename(path))
    end
  rescue ex
    STDERR.puts "Failed to save recording to #{path}: #{ex.message}"
  end
end
