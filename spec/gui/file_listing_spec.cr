require "spec"
require "file_utils"
require "../../src/gui/core/file_listing"

private def in_tmp_dir(&)
  dir = File.join(Dir.tempdir, "file_listing_spec_#{Process.pid}_#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe Gui::FileListing do
  describe ".entries" do
    it "lists the parent, then directories, then matching files, each in alphabetical order" do
      in_tmp_dir do |dir|
        Dir.mkdir(File.join(dir, "zeta"))
        Dir.mkdir(File.join(dir, "Alpha"))
        File.write(File.join(dir, "b.psg"), "")
        File.write(File.join(dir, "A.YM"), "")
        entries = Gui::FileListing.entries(dir, [".psg", ".ym"])
        entries.map { |entry| {entry[0], entry[2]} }.should eq([
          {"..", :parent}, {"Alpha", :dir}, {"zeta", :dir}, {"A.YM", :file}, {"b.psg", :file},
        ])
        entries[0][1].should eq(File.dirname(dir))
        entries[3][1].should eq(File.join(dir, "A.YM"))
      end
    end

    it "leaves out hidden names and files with other extensions" do
      in_tmp_dir do |dir|
        Dir.mkdir(File.join(dir, ".hidden"))
        File.write(File.join(dir, ".dot.psg"), "")
        File.write(File.join(dir, "notes.txt"), "")
        File.write(File.join(dir, "tune.psg"), "")
        Gui::FileListing.entries(dir, [".psg"]).map(&.[0]).should eq(["..", "tune.psg"])
      end
    end

    it "lists a directory that cannot be read as only its parent" do
      in_tmp_dir do |dir|
        locked = File.join(dir, "locked")
        Dir.mkdir(locked)
        File.write(File.join(locked, "tune.psg"), "")
        File.chmod(locked, 0o000)
        begin
          Gui::FileListing.entries(locked, [".psg"]).map { |entry| {entry[0], entry[2]} }.should eq([{"..", :parent}])
          expect_raises(File::Error) { Gui::FileListing.entries!(locked, [".psg"]) }
        ensure
          File.chmod(locked, 0o755)
        end
      end
    end

    it "has no parent entry at the root and nothing for a missing directory" do
      Gui::FileListing.entries("/", [".psg"]).none? { |entry| entry[2] == :parent }.should be_true
      Gui::FileListing.entries("/no/such/dir/here", [".psg"]).map(&.[2]).should eq([:parent])
    end
  end

  describe ".search" do
    entries = [{"..", "/", :parent}, {"Manic Miner.tap", "/a", :file}, {"Communism.tap", "/b", :file},
               {"other.tap", "/c", :file}] of Gui::FileListing::Entry

    it "keeps the list for an empty query" do
      Gui::FileListing.search(entries, "").should eq(entries)
    end

    it "ranks matches best first and drops what does not match and the parent entry" do
      Gui::FileListing.search(entries, "mm").map(&.[0]).should eq(["Manic Miner.tap", "Communism.tap"])
    end

    it "breaks ties alphabetically" do
      same = [{"b.tap", "/b", :file}, {"a.tap", "/a", :file}] of Gui::FileListing::Entry
      Gui::FileListing.search(same, "tap").map(&.[0]).should eq(["a.tap", "b.tap"])
    end
  end

  describe ".neighbor" do
    it "gives the next and previous file of the directory, and nil past the ends" do
      in_tmp_dir do |dir|
        Dir.mkdir(File.join(dir, "sub"))
        %w[a.psg b.psg c.psg skip.txt].each { |name| File.write(File.join(dir, name), "") }
        b = File.join(dir, "b.psg")
        Gui::FileListing.neighbor(b, 1, [".psg"]).should eq(File.join(dir, "c.psg"))
        Gui::FileListing.neighbor(b, -1, [".psg"]).should eq(File.join(dir, "a.psg"))
        Gui::FileListing.neighbor(File.join(dir, "c.psg"), 1, [".psg"]).should be_nil
        Gui::FileListing.neighbor(File.join(dir, "a.psg"), -1, [".psg"]).should be_nil
        Gui::FileListing.neighbor(File.join(dir, "missing.psg"), 1, [".psg"]).should be_nil
      end
    end
  end

  describe ".neighbor_among" do
    it "uses the entries it is given" do
      entries = [
        {"..", "/x", :parent}, {"a.psg", "/d/a.psg", :file}, {"sub", "/d/sub", :dir}, {"b.psg", "/d/b.psg", :file},
      ]
      Gui::FileListing.neighbor_among(entries, "/d/a.psg", 1).should eq("/d/b.psg")
      Gui::FileListing.neighbor_among(entries, "/d/b.psg", -1).should eq("/d/a.psg")
      Gui::FileListing.neighbor_among(entries, "/d/b.psg", 1).should be_nil
      Gui::FileListing.neighbor_among(entries, "/d/missing.psg", 1).should be_nil
    end
  end

  describe Gui::FileListing::Cache do
    # The modification time of *dir*, set by hand so two changes within one clock tick still differ.
    stamp = ->(dir : String, second : Int32) { File.touch(dir, Time.utc(2020, 1, 1, 0, 0, second)) }

    it "gives the same entries again while the directory has not changed" do
      in_tmp_dir do |dir|
        File.write(File.join(dir, "a.psg"), "")
        stamp.call(dir, 1)
        cache = Gui::FileListing::Cache.new
        first = cache.entries(dir, [".psg"])
        cache.entries(dir, [".psg"]).should be(first)
      end
    end

    it "reads the directory again when its modification time changes" do
      in_tmp_dir do |dir|
        File.write(File.join(dir, "a.psg"), "")
        stamp.call(dir, 1)
        cache = Gui::FileListing::Cache.new
        cache.entries(dir, [".psg"]).map(&.[0]).should eq(["..", "a.psg"])
        File.write(File.join(dir, "b.psg"), "")
        stamp.call(dir, 2)
        cache.entries(dir, [".psg"]).map(&.[0]).should eq(["..", "a.psg", "b.psg"])
      end
    end

    it "reads the directory again for other extensions" do
      in_tmp_dir do |dir|
        File.write(File.join(dir, "a.psg"), "")
        File.write(File.join(dir, "b.ym"), "")
        stamp.call(dir, 1)
        cache = Gui::FileListing::Cache.new
        cache.entries(dir, [".psg"]).map(&.[0]).should eq(["..", "a.psg"])
        cache.entries(dir, [".psg", ".ym"]).map(&.[0]).should eq(["..", "a.psg", "b.ym"])
      end
    end

    it "keeps the entries of several directories apart" do
      in_tmp_dir do |dir|
        one = File.join(dir, "one")
        two = File.join(dir, "two")
        Dir.mkdir(one)
        Dir.mkdir(two)
        File.write(File.join(one, "a.psg"), "")
        File.write(File.join(two, "b.psg"), "")
        cache = Gui::FileListing::Cache.new
        cache.entries(one, [".psg"]).map(&.[0]).should eq(["..", "a.psg"])
        cache.entries(two, [".psg"]).map(&.[0]).should eq(["..", "b.psg"])
      end
    end

    it "does not remember a directory it could not read" do
      in_tmp_dir do |dir|
        locked = File.join(dir, "locked")
        Dir.mkdir(locked)
        File.write(File.join(locked, "tune.psg"), "")
        stamp.call(locked, 1)
        cache = Gui::FileListing::Cache.new
        File.chmod(locked, 0o000)
        begin
          cache.entries(locked, [".psg"]).map(&.[0]).should eq([".."])
        ensure
          File.chmod(locked, 0o755)
        end
        stamp.call(locked, 1)
        cache.entries(locked, [".psg"]).map(&.[0]).should eq(["..", "tune.psg"])
      end
    end

    it "does not read a missing directory as a directory it remembers" do
      cache = Gui::FileListing::Cache.new
      cache.entries("/no/such/dir/here", [".psg"]).map(&.[2]).should eq([:parent])
    end

    it "forgets the oldest directory past its limit" do
      in_tmp_dir do |dir|
        dirs = (0..Gui::FileListing::Cache::MAX_DIRECTORIES).map do |i|
          path = File.join(dir, "d#{i}")
          Dir.mkdir(path)
          stamp.call(path, 1)
          path
        end
        cache = Gui::FileListing::Cache.new
        first = cache.entries(dirs.first, [".psg"])
        dirs.skip(1).each { |path| cache.entries(path, [".psg"]) }
        cache.entries(dirs.first, [".psg"]).should_not be(first) # read again: it had been forgotten
        cache.entries(dirs.last, [".psg"]).should be(cache.entries(dirs.last, [".psg"]))
      end
    end
  end
end
