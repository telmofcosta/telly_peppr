require "spec"
require "file_utils"
require "../../src/tunes"

private def in_tmp_dir(&)
  dir = File.join(Dir.tempdir, "file_preview_spec_#{Process.pid}_#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A PSG file (documentation/file_formats/ay_music/psg.md): 16-byte header, then two frames with one write.
private def psg_file(dir : String) : String
  body = [0, 0x10, 0xFF, 0xFF, 0xFD]
  header = [0x50, 0x53, 0x47, 0x1A, 0, 0] + Array.new(10, 0)
  path = File.join(dir, "tune.psg")
  File.write(path, Bytes.new(header.size + body.size) { |i| (i < 16 ? header[i] : body[i - 16]).to_u8 })
  path
end

private def value(preview : Tunes::FilePreview, label : String) : String?
  preview.items.find { |item| item.label == label }.try(&.value)
end

describe Tunes::FilePreview do
  it "lists what the loader read, then the length, chips, writes and file size" do
    in_tmp_dir do |dir|
      preview = Tunes::FilePreview.of(psg_file(dir))
      preview.error.should be_nil
      value(preview, "Format").should eq("PSG")
      value(preview, "Length").should eq("0:00 (0.04 s)")
      value(preview, "Chips").should eq("1")
      value(preview, "Register writes").should eq("1")
      value(preview, "File size").should eq("21 bytes")
      preview.items.map(&.label).last(4).should eq(["Length", "Chips", "Register writes", "File size"])
    end
  end

  it "gives the reason when the file is not a music file" do
    in_tmp_dir do |dir|
      path = File.join(dir, "bad.psg")
      File.write(path, "not music at all")
      preview = Tunes::FilePreview.of(path)
      preview.items.should be_empty
      preview.error.to_s.should contain("not a supported music file")
    end
  end

  it "gives the reason when the file cannot be opened" do
    preview = Tunes::FilePreview.of("/no/such/file.psg")
    preview.items.should be_empty
    preview.error.should_not be_nil
  end

  it "gives the same facts for a song that is already loaded" do
    in_tmp_dir do |dir|
      path = psg_file(dir)
      from_song = Tunes::FilePreview.of_song(Tunes::Loader.load(path), File.size(path))
      from_song.items.map { |item| {item.label, item.value} }.should eq(
        Tunes::FilePreview.of(path).items.map { |item| {item.label, item.value} })
    end
  end
end
