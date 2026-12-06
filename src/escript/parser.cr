# Parser for `.escript` files. Consumes Lexer output, validates verb
# semantics, and produces a `Script` value: header config (machine,
# snapshot/tape/floppy/betadisk, trace-tape, stop-at-pc) plus a
# time-ordered list of events.
#
# All structural and per-verb errors raise ParseError with a line number
# so messages render as `<path>:<line>: <message>`.

require "../config/settings"

module Escript
  # An anchored event in the timeline. Single struct with per-kind nilable
  # fields - pragmatic over a class hierarchy for this small, stable verb
  # set. The runner dispatches on `kind` and reads the relevant fields.
  struct Event
    enum Kind
      KeyDown
      KeyUp
      Press
      TapePlay
      TapeStop
      SaveSnapshot
      SaveZ80
      DumpMem
      DumpScreen
      Disasm
      Stop
      JoyDown
      JoyUp
    end

    enum JoyDirection
      Up
      Down
      Left
      Right
      Fire
    end

    getter line_number : Int32
    getter tstates : Int64
    getter kind : Kind
    getter keys : Array(String)?
    getter hold_tstates : Int64?
    getter path : String?
    getter addr : UInt16?
    getter length : Int32?
    getter count : Int32?
    getter scale : Int32?
    getter border_mode : Config::BorderMode
    getter? blend : Bool
    getter joy_direction : JoyDirection?

    def initialize(@line_number, @tstates, @kind,
                   @keys = nil, @hold_tstates = nil, @path = nil,
                   @addr = nil, @length = nil, @count = nil,
                   @scale = nil, @border_mode = Config::BorderMode::None, @blend = false,
                   @joy_direction = nil)
    end

    # Bang accessors that raise instead of returning nil. Safe to call when
    # the parser has populated the field for this kind; callers in
    # `Runner#fire` rely on per-kind invariants set at parse time.
    def keys! : Array(String)
      @keys || raise "escript: missing keys for #{@kind} on line #{@line_number}"
    end

    def hold_tstates! : Int64
      @hold_tstates || raise "escript: missing hold for #{@kind} on line #{@line_number}"
    end

    def path! : String
      @path || raise "escript: missing path for #{@kind} on line #{@line_number}"
    end

    def addr! : UInt16
      @addr || raise "escript: missing addr for #{@kind} on line #{@line_number}"
    end

    def length! : Int32
      @length || raise "escript: missing length for #{@kind} on line #{@line_number}"
    end

    def count! : Int32
      @count || raise "escript: missing count for #{@kind} on line #{@line_number}"
    end

    def joy_direction! : JoyDirection
      @joy_direction || raise "escript: missing joy_direction for #{@kind} on line #{@line_number}"
    end
  end

  # The parsed result of an .escript file.
  struct Script
    getter source : String
    getter machine : String
    getter snapshot_path : String?
    getter tape_path : String?
    getter floppy_path : String?
    getter betadisk_path : String?
    getter? trace_tape : Bool
    getter trace_tape_ear_out : String?
    getter trace_tape_pc_out : String?
    getter stop_at_pcs : Array(UInt16)
    getter stop_at_pc_save_snapshot : String?
    getter events : Array(Event)
    getter? has_unconditional_stop : Bool

    def initialize(@source, @machine,
                   @snapshot_path, @tape_path, @floppy_path, @betadisk_path,
                   @trace_tape, @trace_tape_ear_out, @trace_tape_pc_out,
                   @stop_at_pcs, @stop_at_pc_save_snapshot, @events, @has_unconditional_stop)
    end

    def frame_tstates : Int64
      Parser.frame_tstates_for(@machine)
    end
  end

  module Parser
    FRAME_TSTATES_48K      = 69888_i64
    FRAME_TSTATES_128K     = 70908_i64
    FRAME_TSTATES_PENTAGON = 71680_i64

    DEFAULT_PRESS_HOLD_FRAMES = 5_i64

    HEADER_VERBS = {"machine", "snapshot", "tape", "floppy", "betadisk",
                    "trace-tape", "stop-at-pc"}
    EVENT_VERBS = {"key-down", "key-up", "press",
                   "tape-play", "tape-stop",
                   "save-snapshot", "save-z80", "dump-mem", "dump-screen", "disasm",
                   "stop",
                   "joy-down", "joy-up"}

    # `.rzx` joins the snapshot bucket because loading one boots the
    # embedded snapshot before starting playback - from a script writer's
    # perspective it's the same affordance as `.z80` etc.
    SNAPSHOT_EXTS = {".z80", ".sna", ".szx", ".ezx", ".dux", ".rzx", ".zxp"}
    TAPE_EXTS     = {".tap", ".tzx"}
    FLOPPY_EXTS   = {".dsk"}
    BETADISK_EXTS = {".trd", ".scl"}

    def self.frame_tstates_for(machine : String) : Int64
      case machine
      when "48k"                     then FRAME_TSTATES_48K
      when "128k", "+2", "+2A", "+3" then FRAME_TSTATES_128K
      when "zxpoly"                  then FRAME_TSTATES_128K
      when "pentagon"                then FRAME_TSTATES_PENTAGON
      else                                raise "unknown machine: #{machine}"
      end
    end

    # Top-level entry: parse a script from source text.
    def self.parse(source : String, path : String, headless : Bool) : Script
      lines = Lexer.tokenize(source, path)
      ParseState.new(path, headless).parse(lines)
    end

    # Convenience: parse a script from a file path.
    def self.parse_file(path : String, headless : Bool) : Script
      parse(File.read(path), path, headless)
    end

    # The snapshot formats `stop-at-pc save-snapshot=` can write, picked by the extension of the path.
    STOP_SNAPSHOT_EXTENSIONS = {".z80", ".sna", ".szx"}

    # Mutable parser state. One instance per script.
    private class ParseState
      @machine : String?
      @snapshot_path : String?
      @tape_path : String?
      @floppy_path : String?
      @betadisk_path : String?
      @trace_tape : Bool = false
      @trace_tape_ear_out : String?
      @trace_tape_pc_out : String?
      @stop_at_pcs = [] of UInt16
      @stop_at_pc_save_snapshot : String?
      @events = [] of Event
      @last_anchor_tstates = 0_i64
      @last_anchor_seen = false
      @has_unconditional_stop = false
      @stop_line : Int32 = 0
      @first_event_line : Int32 = 0
      @stop_at_pc_line : Int32 = 0

      def initialize(@source : String, @headless : Bool)
      end

      def parse(lines : Array(Lexer::Line)) : Script
        lines.each { |line| parse_line(line) }
        validate_terminal_rules
        machine = @machine
        raise ParseError.new(@source, 1, "missing required 'machine' directive") if machine.nil?
        Script.new(@source, machine,
          @snapshot_path, @tape_path, @floppy_path, @betadisk_path,
          @trace_tape, @trace_tape_ear_out, @trace_tape_pc_out,
          @stop_at_pcs, @stop_at_pc_save_snapshot, @events, @has_unconditional_stop)
      end

      private def parse_line(line : Lexer::Line) : Nil
        if anchor = line.anchor
          parse_event(line, anchor)
        else
          parse_directive(line)
        end
      end

      private def parse_directive(line : Lexer::Line) : Nil
        verb = line.verb
        unless HEADER_VERBS.includes?(verb)
          if EVENT_VERBS.includes?(verb)
            raise ParseError.new(@source, line.number,
              "verb '#{verb}' requires an anchor (e.g., '@F100 #{verb}')")
          else
            raise ParseError.new(@source, line.number, "unknown verb '#{verb}'")
          end
        end
        if @first_event_line > 0
          raise ParseError.new(@source, line.number,
            "'#{verb}' is a header directive; must appear before any anchored event " \
            "(first event at line #{@first_event_line})")
        end
        case verb
        when "machine"    then parse_machine(line)
        when "snapshot"   then parse_snapshot(line)
        when "tape"       then parse_tape(line)
        when "floppy"     then parse_floppy(line)
        when "betadisk"   then parse_betadisk(line)
        when "trace-tape" then parse_trace_tape(line)
        when "stop-at-pc" then parse_stop_at_pc(line)
        end
      end

      private def parse_event(line : Lexer::Line, anchor : Lexer::Anchor) : Nil
        verb = line.verb
        unless EVENT_VERBS.includes?(verb)
          if HEADER_VERBS.includes?(verb)
            raise ParseError.new(@source, line.number,
              "'#{verb}' is a header directive; remove the anchor")
          else
            raise ParseError.new(@source, line.number, "unknown verb '#{verb}'")
          end
        end
        if @machine.nil?
          raise ParseError.new(@source, line.number,
            "anchored event before 'machine' directive - 'machine' is required first")
        end
        if @has_unconditional_stop
          raise ParseError.new(@source, line.number,
            "event scheduled after unconditional 'stop' (line #{@stop_line}) is unreachable")
        end
        tstates = resolve_anchor(anchor, line.number)
        if @last_anchor_seen && tstates < @last_anchor_tstates
          raise ParseError.new(@source, line.number,
            "anchor #{anchor.raw} resolves to T=#{tstates} which is before previous anchor " \
            "at T=#{@last_anchor_tstates}")
        end
        @last_anchor_tstates = tstates
        @last_anchor_seen = true
        @first_event_line = line.number if @first_event_line == 0
        event = build_event(line, tstates)
        @events << event
        if event.kind == Event::Kind::Stop
          @has_unconditional_stop = true
          @stop_line = line.number
        end
      end

      private def resolve_anchor(anchor : Lexer::Anchor, line_number : Int32) : Int64
        per_unit = case anchor.unit
                   when Lexer::Unit::T then 1_i64
                   else                     Parser.frame_tstates_for((@machine || raise "machine unset"))
                   end
        delta = anchor.value * per_unit
        if anchor.relative
          @last_anchor_tstates + delta
        else
          delta
        end
      end

      # ameba:disable Metrics/CyclomaticComplexity
      private def build_event(line : Lexer::Line, tstates : Int64) : Event
        case line.verb
        when "key-down"      then build_key_event(line, tstates, Event::Kind::KeyDown)
        when "key-up"        then build_key_event(line, tstates, Event::Kind::KeyUp)
        when "press"         then build_press(line, tstates)
        when "tape-play"     then build_no_args(line, tstates, Event::Kind::TapePlay)
        when "tape-stop"     then build_no_args(line, tstates, Event::Kind::TapeStop)
        when "save-snapshot" then build_path_only(line, tstates, Event::Kind::SaveSnapshot)
        when "save-z80"      then build_path_only(line, tstates, Event::Kind::SaveZ80)
        when "dump-mem"      then build_dump_mem(line, tstates)
        when "dump-screen"   then build_dump_screen(line, tstates)
        when "disasm"        then build_disasm(line, tstates)
        when "stop"          then build_no_args(line, tstates, Event::Kind::Stop)
        when "joy-down"      then build_joy(line, tstates, Event::Kind::JoyDown)
        when "joy-up"        then build_joy(line, tstates, Event::Kind::JoyUp)
        else                      raise "unreachable"
        end
      end

      private def build_joy(line : Lexer::Line, tstates : Int64, kind : Event::Kind) : Event
        require_positional_count(line, 1)
        dir_str = line.args[0].value
        dir = case dir_str.downcase
              when "up"    then Event::JoyDirection::Up
              when "down"  then Event::JoyDirection::Down
              when "left"  then Event::JoyDirection::Left
              when "right" then Event::JoyDirection::Right
              when "fire"  then Event::JoyDirection::Fire
              else              raise ParseError.new(@source, line.number,
                "'#{line.verb}' direction must be one of Up/Down/Left/Right/Fire; got #{dir_str.inspect}")
              end
        Event.new(line.number, tstates, kind, joy_direction: dir)
      end

      private def build_key_event(line : Lexer::Line, tstates : Int64, kind : Event::Kind) : Event
        require_positional_count(line, 1)
        keys = parse_compound_key(line, line.args[0].value)
        Event.new(line.number, tstates, kind, keys: keys)
      end

      private def build_press(line : Lexer::Line, tstates : Int64) : Event
        positional, named = split_args(line)
        if positional.size != 1
          raise ParseError.new(@source, line.number,
            "'press' takes exactly one KEY argument; got #{positional.size}")
        end
        keys = parse_compound_key(line, positional[0].value)
        hold = if hold_str = named["hold"]?
                 parse_duration(hold_str, line.number, "hold")
               else
                 DEFAULT_PRESS_HOLD_FRAMES * Parser.frame_tstates_for((@machine || raise "machine unset"))
               end
        forbid_extra_named(line, named, {"hold"})
        Event.new(line.number, tstates, Event::Kind::Press, keys: keys, hold_tstates: hold)
      end

      private def build_no_args(line : Lexer::Line, tstates : Int64, kind : Event::Kind) : Event
        if !line.args.empty?
          raise ParseError.new(@source, line.number,
            "'#{line.verb}' takes no arguments; got #{line.args.size}")
        end
        Event.new(line.number, tstates, kind)
      end

      private def build_path_only(line : Lexer::Line, tstates : Int64, kind : Event::Kind) : Event
        require_positional_count(line, 1)
        Event.new(line.number, tstates, kind, path: line.args[0].value)
      end

      private def build_dump_mem(line : Lexer::Line, tstates : Int64) : Event
        positional, named = split_args(line)
        if positional.size != 2
          raise ParseError.new(@source, line.number,
            "'dump-mem' takes 'addr:len path'; got #{positional.size} positional arg(s)")
        end
        forbid_named(line, named, "dump-mem")
        addr_len = positional[0].value
        idx = addr_len.index(':')
        if idx.nil?
          raise ParseError.new(@source, line.number,
            "'dump-mem' first arg must be addr:len, got #{addr_len.inspect}")
        end
        addr_str = addr_len[0...idx]
        len_str = addr_len[(idx + 1)..]
        addr = Lexer.parse_number(addr_str, line.number, @source, "dump-mem addr")
        len = Lexer.parse_number(len_str, line.number, @source, "dump-mem len")
        if addr < 0 || addr > 0xFFFF
          raise ParseError.new(@source, line.number, "'dump-mem' addr out of range (0..0xFFFF): #{addr_str}")
        end
        if len <= 0 || len > 0x1_0000
          raise ParseError.new(@source, line.number, "'dump-mem' len must be 1..65536: #{len_str}")
        end
        Event.new(line.number, tstates, Event::Kind::DumpMem,
          addr: addr.to_u16, length: len.to_i32, path: positional[1].value)
      end

      DUMP_SCREEN_FLAGS = {"border", "half-border", "blend"}

      private def build_dump_screen(line : Lexer::Line, tstates : Int64) : Event
        positional = [] of Lexer::Token
        scale = nil
        flags = {} of String => Bool
        line.args.each do |arg|
          if !arg.quoted && DUMP_SCREEN_FLAGS.includes?(arg.value)
            flags[arg.value] = true
          elsif !arg.quoted && arg.value.includes?('=') && !arg.value.starts_with?('=')
            scale = parse_dump_screen_named(line, arg.value)
          else
            positional << arg
          end
        end
        if positional.size != 1
          raise ParseError.new(@source, line.number,
            "'dump-screen' takes 'path' positional; got #{positional.size}")
        end
        Event.new(line.number, tstates, Event::Kind::DumpScreen,
          path: positional[0].value, scale: scale,
          border_mode: dump_screen_border_mode(line, flags),
          blend: flags.has_key?("blend"))
      end

      private def dump_screen_border_mode(line : Lexer::Line,
                                          flags : Hash(String, Bool)) : Config::BorderMode
        if flags.has_key?("border") && flags.has_key?("half-border")
          raise ParseError.new(@source, line.number,
            "'dump-screen' flags 'border' and 'half-border' are mutually exclusive")
        end
        return Config::BorderMode::Full if flags.has_key?("border")
        return Config::BorderMode::Half if flags.has_key?("half-border")
        Config::BorderMode::None
      end

      private def parse_dump_screen_named(line : Lexer::Line, raw : String) : Int32
        idx = raw.index!('=')
        key = raw[0...idx]
        value = raw[(idx + 1)..]
        unless key == "scale"
          raise ParseError.new(@source, line.number, "'dump-screen' unknown named arg #{key.inspect}")
        end
        sn = Lexer.parse_number(value, line.number, @source, "dump-screen scale")
        if sn < 1 || sn > 32
          raise ParseError.new(@source, line.number, "'dump-screen' scale must be 1..32, got #{sn}")
        end
        sn.to_i32
      end

      private def build_disasm(line : Lexer::Line, tstates : Int64) : Event
        positional, named = split_args(line)
        if positional.size != 2
          raise ParseError.new(@source, line.number,
            "'disasm' takes 'addr path' positional; got #{positional.size}")
        end
        addr = Lexer.parse_number(positional[0].value, line.number, @source, "disasm addr")
        if addr < 0 || addr > 0xFFFF
          raise ParseError.new(@source, line.number, "'disasm' addr out of range: #{positional[0].value}")
        end
        count = 32
        named.each do |k, v|
          case k
          when "count"
            cn = Lexer.parse_number(v, line.number, @source, "disasm count")
            if cn <= 0 || cn > 4096
              raise ParseError.new(@source, line.number, "'disasm' count must be 1..4096, got #{cn}")
            end
            count = cn.to_i32
          else
            raise ParseError.new(@source, line.number, "'disasm' unknown named arg #{k.inspect}")
          end
        end
        Event.new(line.number, tstates, Event::Kind::Disasm,
          addr: addr.to_u16, count: count, path: positional[1].value)
      end

      # --- header verb handlers ---

      private def parse_machine(line : Lexer::Line) : Nil
        require_positional_count(line, 1)
        v = line.args[0].value
        unless v == "48k" || v == "128k" || v == "+2" || v == "+2A" || v == "+3" || v == "pentagon" || v == "zxpoly"
          raise ParseError.new(@source, line.number,
            "'machine' must be '48k', '128k', '+2', '+2A', '+3', 'pentagon', or 'zxpoly', got #{v.inspect}")
        end
        if @machine
          raise ParseError.new(@source, line.number, "'machine' already set on an earlier line")
        end
        @machine = v
      end

      private def parse_snapshot(line : Lexer::Line) : Nil
        require_positional_count(line, 1)
        path = line.args[0].value
        require_extension(line, path, SNAPSHOT_EXTS, "snapshot")
        raise ParseError.new(@source, line.number, "'snapshot' already set on an earlier line") if @snapshot_path
        @snapshot_path = path
      end

      private def parse_tape(line : Lexer::Line) : Nil
        require_positional_count(line, 1)
        path = line.args[0].value
        require_extension(line, path, TAPE_EXTS, "tape")
        raise ParseError.new(@source, line.number, "'tape' already set on an earlier line") if @tape_path
        @tape_path = path
      end

      private def parse_floppy(line : Lexer::Line) : Nil
        require_positional_count(line, 1)
        path = line.args[0].value
        require_extension(line, path, FLOPPY_EXTS, "floppy")
        require_machine(line, "floppy", "+3")
        raise ParseError.new(@source, line.number, "'floppy' already set on an earlier line") if @floppy_path
        @floppy_path = path
      end

      private def parse_betadisk(line : Lexer::Line) : Nil
        require_positional_count(line, 1)
        path = line.args[0].value
        require_extension(line, path, BETADISK_EXTS, "betadisk")
        require_machine(line, "betadisk", "pentagon", "zxpoly")
        raise ParseError.new(@source, line.number, "'betadisk' already set on an earlier line") if @betadisk_path
        @betadisk_path = path
      end

      private def require_machine(line : Lexer::Line, verb : String, *expected : String) : Nil
        machine = @machine
        if machine.nil?
          raise ParseError.new(@source, line.number,
            "'#{verb}' requires the 'machine' directive to appear earlier in the file")
        end
        unless expected.includes?(machine)
          raise ParseError.new(@source, line.number,
            "'#{verb}' requires machine '#{expected.join("' or '")}'; current machine is '#{machine}'")
        end
      end

      private def require_extension(line : Lexer::Line, path : String,
                                    allowed : Tuple, verb : String) : Nil
        ext = File.extname(path).downcase
        return if allowed.includes?(ext)
        raise ParseError.new(@source, line.number,
          "'#{verb}' path must end in one of #{allowed.join(", ")}; got #{path.inspect}")
      end

      private def parse_trace_tape(line : Lexer::Line) : Nil
        positional, named = split_args(line)
        if !positional.empty?
          raise ParseError.new(@source, line.number,
            "'trace-tape' takes only named args (ear-out=, pc-out=)")
        end
        @trace_tape = true
        named.each do |k, v|
          case k
          when "ear-out" then @trace_tape_ear_out = v
          when "pc-out"  then @trace_tape_pc_out = v
          else                raise ParseError.new(@source, line.number, "'trace-tape' unknown named arg #{k.inspect}")
          end
        end
      end

      private def parse_stop_at_pc(line : Lexer::Line) : Nil
        positional, named = split_args(line)
        named.each do |k, v|
          unless k == "save-snapshot"
            raise ParseError.new(@source, line.number, "'stop-at-pc' unknown named arg #{k.inspect}")
          end
          if @stop_at_pc_save_snapshot
            raise ParseError.new(@source, line.number, "'stop-at-pc' save-snapshot= given more than once")
          end
          unless STOP_SNAPSHOT_EXTENSIONS.includes?(File.extname(v).downcase)
            raise ParseError.new(@source, line.number,
              "'stop-at-pc' save-snapshot= needs a path ending in .z80, .sna or .szx (got #{v.inspect})")
          end
          @stop_at_pc_save_snapshot = v
        end
        if positional.empty?
          raise ParseError.new(@source, line.number, "'stop-at-pc' requires at least one address")
        end
        @stop_at_pc_line = line.number
        positional.each do |arg|
          # Each positional may be a comma-separated list.
          arg.value.split(',').each do |part|
            p = part.strip
            next if p.empty?
            n = Lexer.parse_number(p, line.number, @source, "stop-at-pc addr")
            if n < 0 || n > 0xFFFF
              raise ParseError.new(@source, line.number, "'stop-at-pc' addr out of range: #{p}")
            end
            @stop_at_pcs << n.to_u16
          end
        end
      end

      # --- helpers ---

      private def split_args(line : Lexer::Line) : Tuple(Array(Lexer::Token), Hash(String, String))
        positional = [] of Lexer::Token
        named = {} of String => String
        line.args.each do |arg|
          if !arg.quoted && arg.value.includes?('=') && !arg.value.starts_with?('=')
            idx = arg.value.index!('=')
            key = arg.value[0...idx]
            value = arg.value[(idx + 1)..]
            unless key.matches?(/\A[a-z][a-z0-9-]*\z/)
              raise ParseError.new(@source, line.number, "invalid named-arg key #{key.inspect}")
            end
            named[key] = value
          else
            positional << arg
          end
        end
        {positional, named}
      end

      private def require_positional_count(line : Lexer::Line, n : Int32) : Nil
        positional, _named = split_args(line)
        if positional.size != n
          raise ParseError.new(@source, line.number,
            "'#{line.verb}' expects #{n} positional arg(s); got #{positional.size}")
        end
      end

      private def forbid_named(line : Lexer::Line, named : Hash(String, String), verb : String) : Nil
        unless named.empty?
          raise ParseError.new(@source, line.number,
            "'#{verb}' takes no named args; got #{named.keys.first.inspect}")
        end
      end

      private def forbid_extra_named(line : Lexer::Line, named : Hash(String, String),
                                     allowed : Set(String) | Tuple) : Nil
        named.each_key do |k|
          unless allowed.includes?(k)
            raise ParseError.new(@source, line.number, "'#{line.verb}' unknown named arg #{k.inspect}")
          end
        end
      end

      private def parse_duration(s : String, line_number : Int32, label : String) : Int64
        unit = s[-1]?
        unless unit == 'f' || unit == 't'
          raise ParseError.new(@source, line_number,
            "#{label} must end in 'f' (frames) or 't' (T-states); got #{s.inspect}")
        end
        body = s[0...-1]
        n = Lexer.parse_number(body, line_number, @source, label)
        if n < 0
          raise ParseError.new(@source, line_number, "#{label} must be non-negative; got #{s.inspect}")
        end
        if unit == 'f'
          n * Parser.frame_tstates_for((@machine || raise "machine unset"))
        else
          n
        end
      end

      private def parse_compound_key(line : Lexer::Line, raw : String) : Array(String)
        parts = raw.split('+')
        if parts.any?(&.empty?)
          raise ParseError.new(@source, line.number, "malformed compound key #{raw.inspect}")
        end
        parts.each do |part|
          unless Spectrum::Input::Keys.lookup(part)
            raise ParseError.new(@source, line.number, "unknown Spectrum key #{part.inspect} in #{raw.inspect}")
          end
        end
        parts
      end

      private def validate_terminal_rules : Nil
        if @headless
          stop_count = @events.count { |e| e.kind == Event::Kind::Stop }
          if stop_count == 0
            raise ParseError.new(@source, @first_event_line == 0 ? 1 : @first_event_line,
              "headless script must contain exactly one anchored 'stop' event")
          end
          if stop_count > 1
            raise ParseError.new(@source, @stop_line,
              "headless script must contain exactly one anchored 'stop' event; found #{stop_count}")
          end
        end
      end
    end
  end
end
