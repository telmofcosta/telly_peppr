# Save-state browser entry (F7 / File > Save state...).

class Gui::App
  # F7 entry point. Derives a default snapshot filename from the most recently loaded media
  # (replacing the extension with the user's preferred snapshot extension, in the same directory).
  # Falls back to a timestamped name in the browser's current directory when nothing has been loaded
  # yet.
  private def open_save_state_browser : Nil
    ext = save_extension_for(@panels.save_format)
    if loaded = @emu.last_loaded_path
      @panels.browser_dir = File.dirname(loaded)
      stem = File.basename(loaded, File.extname(loaded))
      @panels.open_save_browser("#{stem}#{ext}")
    else
      stamp = Time.local.to_s("%Y%m%d-%H%M%S")
      @panels.open_save_browser("spectrum-#{stamp}#{ext}")
    end
  end

  private def save_extension_for(format : Symbol) : String
    case format
    when :z80 then ".z80"
    when :sna then ".sna"
    else           ".szx"
    end
  end
end
