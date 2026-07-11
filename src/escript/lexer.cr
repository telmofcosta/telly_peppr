# Tokenizer for `.escript` files. Splits a source string into a sequence of `Lexer::Line` records -
# one per non-blank, non-comment line - each carrying its line number, optional anchor, verb, and
# arg tokens. Knows nothing about verb semantics; that's the parser's job.

module Escript
  class ParseError < Exception
    getter line_number : Int32
    getter source : String

    def initialize(@source : String, @line_number : Int32, message : String)
      super("#{@source}:#{@line_number}: #{message}")
    end
  end

  module Lexer
    # A token from the source. `quoted` distinguishes bare tokens from
    # ones that were originally `"..."`-wrapped, so the parser can refuse
    # to interpret a quoted token as a named arg even if it contains `=`.
    record Token, value : String, quoted : Bool

    enum Unit
      T
      F
    end

    # An anchor prefix: `@T<n>`, `@F<n>`, `@+T<n>`, `@+F<n>`.
    record Anchor, unit : Unit, relative : Bool, value : Int64, raw : String

    # A tokenized non-blank line. `anchor` is nil for header directives.
    record Line,
      number : Int32,
      anchor : Anchor?,
      verb : String,
      args : Array(Token)

    # Tokenizes `source`. Returns the list of non-blank lines; comment-only and blank lines are
    # dropped silently. Raises `ParseError` on bad quoting or malformed anchors.
    def self.tokenize(source : String, path : String) : Array(Line)
      result = [] of Line
      source.each_line.with_index(1) do |raw, line_number|
        tokens = tokenize_line(raw, line_number, path)
        next if tokens.empty?
        first = tokens[0]
        anchor = nil
        verb_idx = 0
        if !first.quoted && first.value.starts_with?('@')
          anchor = parse_anchor(first.value, line_number, path)
          verb_idx = 1
        end
        if verb_idx >= tokens.size
          raise ParseError.new(path, line_number, "missing verb after anchor")
        end
        verb_token = tokens[verb_idx]
        if verb_token.quoted
          raise ParseError.new(path, line_number, "verb cannot be a quoted string")
        end
        verb = verb_token.value
        unless verb.matches?(/\A[a-z][a-z0-9-]*\z/)
          raise ParseError.new(path, line_number, "invalid verb #{verb.inspect}")
        end
        args = tokens[(verb_idx + 1)..]
        result << Line.new(line_number, anchor, verb, args)
      end
      result
    end

    # Splits one raw line into Tokens. Strips trailing comment, handles quoted strings, returns []
    # for blank/comment-only lines.
    # ameba:disable Metrics/CyclomaticComplexity
    private def self.tokenize_line(raw : String, line_number : Int32, path : String) : Array(Token)
      tokens = [] of Token
      i = 0
      bytes = raw.to_slice
      while i < bytes.size
        c = bytes[i].chr
        case c
        when ' ', '\t', '\r', '\n'
          i += 1
        when '#'
          break # rest of line is comment
        when '"'
          j = i + 1
          while j < bytes.size && bytes[j].chr != '"'
            j += 1
          end
          if j >= bytes.size
            raise ParseError.new(path, line_number, "unterminated quoted string")
          end
          tokens << Token.new(String.new(bytes[(i + 1)...j]), quoted: true)
          i = j + 1
        else
          j = i
          while j < bytes.size
            cj = bytes[j].chr
            break if cj == ' ' || cj == '\t' || cj == '\r' || cj == '\n' || cj == '#' || cj == '"'
            j += 1
          end
          tokens << Token.new(String.new(bytes[i...j]), quoted: false)
          i = j
        end
      end
      tokens
    end

    # Parses a token like `@T1000`, `@F60`, `@+T1000`, `@+F5`. The number
    # follows the standard rules (decimal/underscored/hex with `0x` or `$`).
    private def self.parse_anchor(token : String, line_number : Int32, path : String) : Anchor
      raw = token
      s = token[1..] # drop leading '@'
      relative = false
      if s.starts_with?('+')
        relative = true
        s = s[1..]
      end
      if s.empty?
        raise ParseError.new(path, line_number, "malformed anchor #{raw.inspect}")
      end
      unit_char = s[0]
      unit = case unit_char
             when 'T' then Unit::T
             when 'F' then Unit::F
             else
               raise ParseError.new(path, line_number, "anchor unit must be T or F: #{raw.inspect}")
             end
      number_str = s[1..]
      if number_str.empty?
        raise ParseError.new(path, line_number, "missing number in anchor #{raw.inspect}")
      end
      value = parse_number(number_str, line_number, path, "anchor #{raw.inspect}")
      if value < 0
        raise ParseError.new(path, line_number, "anchor value must be non-negative: #{raw.inspect}")
      end
      Anchor.new(unit, relative, value, raw)
    end

    # Parses a number literal. Accepts decimal, `0x` hex, `$` hex, with
    # underscores allowed anywhere. Raises ParseError on bad input.
    def self.parse_number(s : String, line_number : Int32, path : String, label : String) : Int64
      cleaned = s.delete('_')
      if cleaned.starts_with?("0x") || cleaned.starts_with?("0X")
        body = cleaned[2..]
        raise ParseError.new(path, line_number, "empty hex literal in #{label}") if body.empty?
        body.to_i64?(16) || raise ParseError.new(path, line_number, "bad hex number in #{label}: #{s.inspect}")
      elsif cleaned.starts_with?('$')
        body = cleaned[1..]
        raise ParseError.new(path, line_number, "empty hex literal in #{label}") if body.empty?
        body.to_i64?(16) || raise ParseError.new(path, line_number, "bad hex number in #{label}: #{s.inspect}")
      else
        cleaned.to_i64? || raise ParseError.new(path, line_number, "bad number in #{label}: #{s.inspect}")
      end
    end
  end
end
