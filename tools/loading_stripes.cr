# Draws the tape loading stripes of the web page's window frame:
# docs/images/stripes-pilot.svg and docs/images/stripes-data.svg.
#
#   crystal run tools/loading_stripes.cr
#
# While the ROM loads a tape it changes the border colour at every edge of the
# signal, and the ULA draws the border one scanline of 224 T-states at a time.
# The edges do not fall at the start of a line, so a colour changes partway
# along a scanline and the bands have stepped edges. Each image is one
# scanline wide (224 units, one per T-state) and one unit tall per scanline;
# the page stretches it across the frame.
#
# Pilot: red and cyan, 2168 T-states per pulse. 28 pulses are 60704 T-states,
# exactly 271 lines, so the image repeats with no seam.
# Data: yellow and blue, two pulses per bit, 855 T-states each for a 0 and
# 1710 for a 1, with random bits. The last pulse is made longer so the image
# ends on a whole line; the colours still alternate across the seam.

LINE_T = 224

RED    = "#d70000"
CYAN   = "#00d7d7"
BLUE   = "#0000d7"
YELLOW = "#d7d700"

# One rect per run of colour: the rest of its first line, the whole lines in
# between as one block, and the start of its last line.
def stripes_svg(pulses : Array(Int32), colours : {String, String}) : String
  total = pulses.sum
  raise "pulses must fill whole lines" unless total % LINE_T == 0
  lines = total // LINE_T
  rects = [] of String
  t = 0
  pulses.each_with_index do |length, i|
    colour = colours[i % 2]
    from = t
    to = t + length
    while from < to
      line = from // LINE_T
      x = from % LINE_T
      if x == 0 && to - from >= LINE_T
        whole = (to - from) // LINE_T
        rects << %(<rect x="0" y="#{line}" width="#{LINE_T}" height="#{whole}" fill="#{colour}"/>)
        from += whole * LINE_T
      else
        stop = {to, (line + 1) * LINE_T}.min
        rects << %(<rect x="#{x}" y="#{line}" width="#{stop - from}" height="1" fill="#{colour}"/>)
        from = stop
      end
    end
    t = to
  end
  String.build do |io|
    io << %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{LINE_T} #{lines}" )
    io << %(width="#{LINE_T}" height="#{lines}" preserveAspectRatio="none" shape-rendering="crispEdges">\n)
    rects.each { |rect| io << rect << '\n' }
    io << "</svg>\n"
  end
end

pilot = Array.new(28, 2168)

random = Random.new(1982)
data = [] of Int32
64.times do
  length = random.next_bool ? 1710 : 855
  data << length << length
end
remainder = data.sum % LINE_T
data[-1] += LINE_T - remainder unless remainder == 0

dir = File.join(__DIR__, "..", "docs", "images")
File.write(File.join(dir, "stripes-pilot.svg"), stripes_svg(pilot, {RED, CYAN}))
File.write(File.join(dir, "stripes-data.svg"), stripes_svg(data, {YELLOW, BLUE}))
puts "pilot: #{pilot.sum // LINE_T} lines, data: #{data.sum // LINE_T} lines"
