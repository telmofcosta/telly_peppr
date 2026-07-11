# Lightweight fuzzy (subsequence) matcher used by the file browser search.
#
# A query matches a candidate when its characters appear in the candidate in
# order, case-insensitively. The returned score rewards matches at word
# boundaries (start of string, after a separator, or a camelCase hump) and
# consecutive runs, and lightly penalises gaps - so "mm" ranks "Manic Miner"
# above "Communism". Matching is greedy left-to-right, which is plenty for
# file names and avoids the cost of an optimal-alignment search.
module Gui::FuzzyMatch
  # Characters that mark a word boundary in a file name.
  SEPARATORS = " _-./()[]"

  BOUNDARY_BONUS    = 15
  CONSECUTIVE_BONUS = 15
  MATCH_BASE        =  5
  GAP_PENALTY       =  1

  # Returns a match score (higher is better), or nil when `query` is not a
  # subsequence of `text`. An empty query matches everything with score 0.
  def self.score(query : String, text : String) : Int32?
    return 0 if query.empty?

    q = query.downcase
    t = text.downcase
    qchars = q.chars

    qi = 0
    total = 0
    prev_matched = false

    t.each_char_with_index do |char, i|
      break if qi >= qchars.size
      if char == qchars[qi]
        bonus = MATCH_BASE
        bonus += BOUNDARY_BONUS if boundary?(text, i)
        bonus += CONSECUTIVE_BONUS if prev_matched
        total += bonus
        qi += 1
        prev_matched = true
      else
        total -= GAP_PENALTY if prev_matched
        prev_matched = false
      end
    end

    qi == qchars.size ? total : nil
  end

  # True when the character at `i` starts a new "word": the first character,
  # one right after a separator, or a lowercase->uppercase camelCase hump.
  private def self.boundary?(text : String, i : Int32) : Bool
    return true if i == 0
    prev = text[i - 1]
    return true if SEPARATORS.includes?(prev)
    prev.lowercase? && text[i].uppercase?
  end
end
