require "spec"
require "../../src/gui/core/fuzzy_match"

describe Gui::FuzzyMatch do
  describe ".score" do
    it "returns 0 for an empty query (matches everything)" do
      Gui::FuzzyMatch.score("", "anything").should eq(0)
    end

    it "matches a contiguous case-insensitive substring" do
      Gui::FuzzyMatch.score("manic", "Manic Miner").should_not be_nil
    end

    it "matches a non-contiguous subsequence" do
      Gui::FuzzyMatch.score("mm", "Manic Miner").should_not be_nil
    end

    it "returns nil when the query is not a subsequence" do
      Gui::FuzzyMatch.score("xyz", "Manic Miner").should be_nil
    end

    it "returns nil when only a prefix of the query matches" do
      Gui::FuzzyMatch.score("manicx", "Manic Miner").should be_nil
    end

    it "ranks word-boundary matches above mid-word ones" do
      boundary = Gui::FuzzyMatch.score("mm", "Manic Miner").not_nil!
      midword = Gui::FuzzyMatch.score("mm", "Communism").not_nil!
      boundary.should be > midword
    end

    it "rewards consecutive matches over scattered ones" do
      contiguous = Gui::FuzzyMatch.score("man", "Manic").not_nil!
      scattered = Gui::FuzzyMatch.score("man", "Mountain").not_nil!
      contiguous.should be > scattered
    end

    it "treats separators as word boundaries" do
      Gui::FuzzyMatch.score("dt", "dizzy_tape").should_not be_nil
    end
  end
end
