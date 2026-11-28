# Spec256 backgrounds: the .B00-.B99 files of a game and the .CFG probes that
# choose between them.
#
# A background file is 320x200 palette indices; the middle 256x192 sits under
# the Spectrum screen. Index 0 means "no background" at that pixel. Where a
# background shows is the renderer's business (see Renderer).
#
# A .CFG probe line is `NN: addr [& m1, m2...] = b1, b2... [; addr ...]`:
# background NN is chosen when every test of the line matches memory (numbers
# are decimal, or hexadecimal with an h suffix). The first matching line wins;
# when none matches, the background stays as it was.
class Spectrum::Spec256::Backgrounds
  FILE_WIDTH   = 320
  FILE_HEIGHT  = 200
  FILE_SIZE    = FILE_WIDTH * FILE_HEIGHT
  PAPER_WIDTH  = 256
  PAPER_HEIGHT = 192
  PAPER_SIZE   = PAPER_WIDTH * PAPER_HEIGHT

  # Bytes at `address` (one value per byte) must equal `values` under `masks`.
  record Test, address : Int32, values : Array(Int32), masks : Array(Int32)

  record Probe, background : Int32, tests : Array(Test)

  # The middle 256x192 of a 320x200 .Bnn file.
  def self.crop(file : Bytes) : Bytes
    raise ArgumentError.new("background must be #{FILE_SIZE} bytes, got #{file.size}") unless file.size == FILE_SIZE
    x0 = (FILE_WIDTH - PAPER_WIDTH) // 2
    y0 = (FILE_HEIGHT - PAPER_HEIGHT) // 2
    paper = Bytes.new(PAPER_SIZE)
    PAPER_HEIGHT.times do |y|
      file[(y0 + y) * FILE_WIDTH + x0, PAPER_WIDTH].copy_to(paper[y * PAPER_WIDTH, PAPER_WIDTH])
    end
    paper
  end

  def self.parse_probes(text : String) : Array(Probe)
    probes = [] of Probe
    text.each_line do |line|
      head, sep, body = line.strip.partition(':')
      next if sep.empty? || !head.each_char.all?(&.ascii_number?) || head.empty?
      tests = body.split(';').map(&.strip).reject(&.empty?).map { |part| parse_test(part) }
      probes << Probe.new(head.to_i, tests)
    end
    probes
  end

  private def self.parse_test(part : String) : Test
    left, _, right = part.partition('=')
    address, _, masks = left.partition('&')
    values = number_list(right)
    mask_list = masks.strip.empty? ? Array.new(values.size, 0xFF) : number_list(masks)
    unless mask_list.size == values.size
      raise ArgumentError.new("probe with #{mask_list.size} masks for #{values.size} bytes: #{part}")
    end
    Test.new(number(address), values, mask_list)
  end

  private def self.number_list(text : String) : Array(Int32)
    text.strip(" []").split(',').map { |item| number(item) }
  end

  private def self.number(text : String) : Int32
    text = text.strip
    text.downcase.ends_with?('h') ? text[0...-1].to_i(16) : text.to_i
  end

  getter selected : Int32?

  # `images` maps a background number to its 256x192 picture.
  def initialize(@images : Hash(Int32, Bytes), @probes : Array(Probe) = [] of Probe)
    @selected = @images.keys.min?
  end

  # Picks the background whose probe matches `memory` now (the first that
  # does); keeps the current one when none matches.
  def update(memory : Spectrum::Memory::RamMapped) : Nil
    @probes.each do |probe|
      if probe.tests.all? { |test| matches?(test, memory) }
        @selected = probe.background
        return
      end
    end
  end

  # The 256x192 picture of the chosen background, or nil when there is none.
  def current : Bytes?
    chosen = @selected
    chosen ? @images[chosen]? : nil
  end

  private def matches?(test : Test, memory : Spectrum::Memory::RamMapped) : Bool
    test.values.each_with_index do |value, i|
      byte = memory.peek(((test.address + i) & 0xFFFF).to_u16).to_i
      mask = test.masks[i]
      return false unless (byte & mask) == (value & mask)
    end
    true
  end
end
