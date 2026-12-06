# Crash log: an unhandled exception is appended, with its stack trace, to `crash.log` in
# `Config::Settings.data_dir`. Compiled only with `-D crash_log` (`make ... CRASH_LOG=1`); release
# builds leave it out. A segmentation fault is not caught here: macOS records it in
# ~/Library/Logs/DiagnosticReports.

require "./settings"

{% if flag?(:crash_log) %}
  module Config::CrashLog
    # Extra lines written before the exception, such as the machine and the last loaded file. The
    # GUI sets it once it has an emulator.
    class_property context : Proc(String)? = nil

    def self.path : String
      File.join(Config::Settings.data_dir, "crash.log")
    end

    def self.write(ex : Exception) : Nil
      Dir.mkdir_p(File.dirname(path))
      File.open(path, "a") do |file|
        file.puts "=== #{Time.local.to_rfc3339}"
        if ctx = context
          file.puts(begin
            ctx.call
          rescue
            "(context unavailable)"
          end)
        end
        ex.inspect_with_backtrace(file)
        file.puts
      end
    rescue
      # Nowhere left to report a failure to write the log.
    end
  end

  at_exit do |_status, ex|
    Config::CrashLog.write(ex) if ex
  end
{% end %}
