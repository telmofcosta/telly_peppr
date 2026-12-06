# Telly Peppr entry point.
#
# Modes:
#   GUI (default):
#     telly-peppr [--machine 48k|128k|+2|+2A|+3|pentagon|zxpoly]
#              [--tape PATH] [--disk PATH] [snapshot]
#
#   Script (drives the emulator from a .escript file):
#     telly-peppr --script PATH [--headless]
#
# ROMs are resolved dynamically by `Config::Paths` based on the
# executable location (see `src/config/paths.cr`).
# See documentation/escript.md for the script format.

require "option_parser"
require "./src/gui/app/app"
require "./src/escript"
require "./src/config/settings"
require "./src/config/crash_log"
require "./src/config/win7_timer"

EXAMPLES = <<-EXAMPLES

  Positional argument:
    snapshot                         A snapshot to load at startup (.z80, .sna, .szx, .ezx, .dux, .zxp).
                                     Tape and disk files must be passed via --tape/--disk.

  Examples:
    telly-peppr game.z80                                    # 48K with snapshot
    telly-peppr --machine 128k --tape game.tzx              # 128K + tape
    telly-peppr --machine +3   --disk game.dsk              # +3 with a disk
    telly-peppr --machine +3 --tape t.tzx --disk d.dsk save.szx
    telly-peppr --script session.escript                    # run a script
    telly-peppr --headless --script session.escript
  EXAMPLES

machine : String? = nil
headless = false
script_path : String? = nil
tape_path : String? = nil
disk_path : String? = nil
snapshot_path : String? = nil

option_parser = OptionParser.new do |opts|
  opts.banner = <<-BANNER
    ZX Spectrum Emulator

    Usage:
      telly-peppr [options] [snapshot]
      telly-peppr --script PATH [--headless]

    Options:
    BANNER

  opts.on("--machine MODEL",
    "Machine model: 48k, 128k, +2, +2A, +3, pentagon, or zxpoly (default: 48k).") { |v| machine = v }
  opts.on("--tape PATH", "Tape image (.tap or .tzx) to insert at startup.") { |v| tape_path = v }
  opts.on("--disk PATH", "Disk image (.dsk for +3, .trd/.scl for pentagon).") { |v| disk_path = v }
  opts.on("--script PATH", "Drive the emulator from a .escript file.") { |v| script_path = v }
  opts.on("--headless", "Run without a window (script mode only).") { headless = true }
  opts.on("-h", "--help", "Show this help message.") do
    puts opts
    puts EXAMPLES
    exit 0
  end

  opts.unknown_args do |args|
    if args.size > 1
      quoted = args.map { |arg| "'#{arg}'" }.join(", ")
      STDERR.puts "Error: only one positional snapshot allowed (got #{quoted})"
      exit 1
    end
    snapshot_path = args.first?
  end

  opts.invalid_option do |flag|
    STDERR.puts "Error: unknown option: #{flag}"
    STDERR.puts opts
    exit 1
  end

  opts.missing_option do |flag|
    STDERR.puts "Error: #{flag} requires a value"
    exit 1
  end
end

option_parser.parse

if headless && script_path.nil?
  STDERR.puts "Error: --headless requires --script"
  STDERR.puts "(see documentation/escript.md for the script syntax)"
  exit 1
end

if path = script_path
  begin
    script = Escript::Parser.parse_file(path, headless: headless)
  rescue ex : Escript::ParseError
    STDERR.puts ex.message
    exit 2
  rescue File::NotFoundError
    STDERR.puts "Error: script not found: #{path}"
    exit 1
  end

  if headless
    exit_code = Escript::Runner.run_headless(script)
    exit exit_code
  else
    emu = Escript::Runner.build_emulator(script)
    runner = Escript::Runner.new(script, emu)
    app = Gui::App.new(emu)
    app.attach_script_runner(runner)
    app.run
    exit 0
  end
end

# No script - classic GUI launch. --machine is a one-shot override; without it we infer from the
# snapshot (when present and the format carries machine info), otherwise fall back to the last
# machine the user ran in the GUI (persisted on clean shutdown).
config = Config::Settings.load

# Reopen last media: with no CLI media override, re-insert the last file the
# user loaded so it's ready to press play. Routed by extension into the same
# load path a CLI arg would take. Silently skipped if the remembered file no
# longer exists.
if machine.nil? && snapshot_path.nil? && tape_path.nil? && disk_path.nil? &&
   !config.last_media.empty? && File.exists?(config.last_media)
  case File.extname(config.last_media).downcase
  when ".tap", ".tzx"         then tape_path = config.last_media
  when ".dsk", ".trd", ".scl" then disk_path = config.last_media
  else                             snapshot_path = config.last_media
  end
end

effective_machine = begin
  Spectrum::Snapshot::Detect.resolve_machine(machine, config.machine, snapshot_path)
rescue ex : ArgumentError
  STDERR.puts "Error: #{ex.message}"
  exit 1
end
emu = Api::TellyPeppr.new(effective_machine)

# Load order: tape, disk, then snapshot. The snapshot replays CPU/memory
# state last; tape and disk just attach media to the ULA / drive.
load_paths = [tape_path, disk_path, snapshot_path].compact
load_paths.each do |filename|
  emu.load_file(filename)
rescue File::NotFoundError
  STDERR.puts "Error: file not found: #{filename}"
  exit 1
rescue File::AccessDeniedError
  STDERR.puts "Error: cannot read #{filename}: permission denied"
  exit 1
rescue ex : ArgumentError
  STDERR.puts "Error: #{ex.message}"
  exit 1
end

app = Gui::App.new(emu, config)
app.run
