require "./fuzzy_match"
require "./strings"

# What a file browser lists: the entries of a directory, and the filter that
# the search box applies to them. No drawing, so it can be tested alone.
module Gui::FileListing
  # {display name, full path, kind}, with kind one of :parent, :dir or :file.
  alias Entry = {String, String, Symbol}

  # The parent directory (unless *dir* is the root), then the directories, then
  # the files that end in one of *extensions* (case does not matter). Names that
  # start with a dot are left out. Each group is in alphabetical order.
  #
  # A directory that cannot be read (no permission, say) lists as only its parent, so the way up is
  # still there.
  def self.entries(dir : String, extensions : Array(String)) : Array(Entry)
    entries!(dir, extensions)
  rescue File::Error
    parent_only(dir)
  end

  # Like `entries`, but a directory that cannot be read raises File::Error.
  def self.entries!(dir : String, extensions : Array(String)) : Array(Entry)
    result = parent_only(dir)
    list(dir, extensions).each do |(name, is_dir)|
      result << {name, File.join(dir, name), is_dir ? :dir : :file}
    end
    result
  end

  # The entries of a directory with nothing in it: the parent, unless *dir* is the root.
  def self.parent_only(dir : String) : Array(Entry)
    result = Array(Entry).new
    parent = File.dirname(dir)
    result << {Gui::Strings::Browser::PARENT_DIR, parent, :parent} unless parent == dir
    result
  end

  # The entries that match *query*, best match first (ties alphabetical). The
  # parent entry is not part of a search. An empty query keeps the list as it is.
  def self.search(entries : Array(Entry), query : String) : Array(Entry)
    return entries if query.empty?
    scored = Array({Int32, Entry}).new
    entries.each do |entry|
      next if entry[2] == :parent
      if score = Gui::FuzzyMatch.score(query, entry[0])
        scored << {score, entry}
      end
    end
    scored.sort_by! { |(match_score, entry)| {-match_score, entry[0].downcase} }
    scored.map { |(_, entry)| entry }
  end

  # The file *step* places after (or before, if negative) *path* among the matching files of its
  # directory, or nil past either end or when *path* is not listed.
  def self.neighbor(path : String, step : Int32, extensions : Array(String)) : String?
    neighbor_among(entries(File.dirname(path), extensions), path, step)
  end

  # Like `neighbor`, for the entries of the directory of *path* when the caller already has them.
  def self.neighbor_among(entries : Array(Entry), path : String, step : Int32) : String?
    files = entries.select { |entry| entry[2] == :file }
    index = files.index { |entry| entry[1] == path }
    return unless index
    target = index + step
    target >= 0 ? files[target]?.try(&.[1]) : nil
  end

  # Remembers the entries of the directories it has read. Reading one costs a `stat` for every name in
  # it, which is too much to do on every frame for a directory of thousands, so a directory is read
  # again only when its modification time changes (a name added, removed or renamed) or when other
  # extensions are asked for.
  class Cache
    # Directories remembered at most; the oldest is forgotten first.
    MAX_DIRECTORIES = 16

    private record Remembered, modified : Time, extensions : Array(String), entries : Array(Entry)

    @remembered = Hash(String, Remembered).new

    def entries(dir : String, extensions : Array(String)) : Array(Entry)
      modified = File.info?(dir).try(&.modification_time)
      if modified && (known = @remembered[dir]?) && known.modified == modified && known.extensions == extensions
        return known.entries
      end
      begin
        found = FileListing.entries!(dir, extensions)
      rescue File::Error
        return FileListing.parent_only(dir) # not remembered: it may be readable the next time
      end
      remember(dir, Remembered.new(modified, extensions.dup, found)) if modified
      found
    end

    private def remember(dir : String, item : Remembered) : Nil
      @remembered.delete(dir)
      @remembered.shift if @remembered.size >= MAX_DIRECTORIES
      @remembered[dir] = item
    end
  end

  private def self.list(dir : String, extensions : Array(String)) : Array({String, Bool})
    found = Array({String, Bool}).new
    return found unless Dir.exists?(dir)
    Dir.each(dir) do |name|
      next if name.starts_with?(".")
      full = File.join(dir, name)
      if File.directory?(full)
        found << {name, true}
      elsif extensions.any? { |extension| name.downcase.ends_with?(extension) }
        found << {name, false}
      end
    rescue
    end
    found.sort_by { |(name, is_dir)| {is_dir ? 0 : 1, name.downcase} }
  end
end
