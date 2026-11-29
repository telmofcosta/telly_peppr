# The ULAX point machine (PPU) with the data translator (DPU) that feeds it.
#
# Eight-pixel registers ("octapixels") are arrays of eight 16-bit words, index
# 0 being the leftmost pixel (pixel 7 in the documents, the high bit of a
# Spectrum byte). The caller hands over every memory access of one Z80
# instruction. Reads fill M and Z, writes fill X; the command found at the
# address of the instruction's last M1 cycle runs once, and its W result is
# written to video memory in each write cycle. See documentation/file_formats/ulax.md.
alias Spectrum::Ulax::Octa = StaticArray(UInt16, 8)

class Spectrum::Ulax::PointMachine
  ACRB_SIZE   = 8
  PIRB_BASE   = Vram::PALETTE_RING
  PIRB_SLOTS  =    128
  PROTECT_TAG = 0xC330

  TERNARY = {
    imask: "pisiiidis",
    pmask: "ppppispds",
    xmask: "pisipsdds",
    xback: "pisipsddd",
  }

  property? full : Bool = false
  property protect_mask : Int32 = 0
  getter vram : Vram
  getter set_paper : UInt16 = Vram::ZX_PAPER
  getter set_ink : UInt16 = Vram::ZX_INK

  @regs : Array(Octa)
  @alt : Array(Octa)
  @acrb_paper : Array(UInt16)
  @acrb_ink : Array(UInt16)
  @acrb_tags : Array(Bool)
  @acrb_ptr : Int32 = 0
  @pirb_ptr : Int32 = 0
  @random : Random
  @m : Octa
  @m_prev : Octa
  @z : Octa
  @z_prev : Octa
  @x : Octa
  @t : Octa

  def initialize(@vram : Vram)
    blank = Octa.new(Vram::ZX_PAPER)
    @regs = Array(Octa).new(16) { blank }
    @alt = Array(Octa).new(16) { blank }
    @m = blank
    @m_prev = blank
    @z = blank
    @z_prev = blank
    @x = blank
    @t = blank
    @acrb_paper = Array(UInt16).new(ACRB_SIZE, Vram::ZX_PAPER)
    @acrb_ink = Array(UInt16).new(ACRB_SIZE, Vram::ZX_INK)
    @acrb_tags = Array(Bool).new(ACRB_SIZE, false)
    @random = Random.new(1)
    load_active
  end

  # The registers and settings that a rewind has to bring back.
  record Saved, regs : Array(Octa), alt : Array(Octa), m : Octa, m_prev : Octa, z : Octa,
    z_prev : Octa, x : Octa, t : Octa, acrb_paper : Array(UInt16), acrb_ink : Array(UInt16),
    acrb_tags : Array(Bool), acrb_ptr : Int32, pirb_ptr : Int32, protect_mask : Int32, full : Bool

  def saved : Saved
    Saved.new(@regs.dup, @alt.dup, @m, @m_prev, @z, @z_prev, @x, @t, @acrb_paper.dup, @acrb_ink.dup,
      @acrb_tags.dup, @acrb_ptr, @pirb_ptr, @protect_mask, @full)
  end

  def saved=(s : Saved)
    @regs = s.regs.dup
    @alt = s.alt.dup
    @m, @m_prev, @z, @z_prev, @x, @t = s.m, s.m_prev, s.z, s.z_prev, s.x, s.t
    @acrb_paper = s.acrb_paper.dup
    @acrb_ink = s.acrb_ink.dup
    @acrb_tags = s.acrb_tags.dup
    @acrb_ptr = s.acrb_ptr
    @pirb_ptr = s.pirb_ptr
    @protect_mask = s.protect_mask
    @full = s.full
    load_active
  end

  def reset_active_colours : Nil
    @acrb_ptr = 0
    ACRB_SIZE.times do |i|
      @acrb_paper[i] = Vram::ZX_PAPER
      @acrb_ink[i] = Vram::ZX_INK
      @acrb_tags[i] = false
    end
    load_active
  end

  private def load_active : Nil
    @set_paper = @acrb_paper[@acrb_ptr]
    @set_ink = @acrb_ink[@acrb_ptr]
  end

  private def store_active : Nil
    @acrb_paper[@acrb_ptr] = @set_paper
    @acrb_ink[@acrb_ptr] = @set_ink
  end

  private def tags? : Bool
    @acrb_tags[@acrb_ptr]
  end

  # --- Per-instruction entry ------------------------------------------------

  # Runs the point-machine side of one Z80 instruction. `opcode_address` is
  # the address of its last M1 cycle and `opcode_byte` the byte fetched there;
  # `locate` gives {page, offset} of an address, or nil outside RAM and ROM.
  def run(log : Spectrum::Spec256::AccessLog, locate : Proc(UInt16, {Int32, Int32}?)) : Nil
    command = fetch_command(log.opcode_address, log.opcode, locate)
    executed = false
    wrote = false
    results = [] of Octa
    write_index = 0

    last_m1 = (0...log.count).reverse_each.find { |index| log.m1?(index) }

    log.count.times do |i|
      if log.m1?(i)
        # The command of a prefix byte runs when the next M1 starts.
        execute(fetch_command(log.addr(i), log.value(i), locate)) unless i == last_m1
        next
      end
      place = locate.call(log.addr(i))
      if log.write?(i)
        @x = bits(log.value(i), @set_ink, @set_paper)
        unless executed
          results, wrote = execute(command)
          executed = true
        end
        if place && wrote && !results.empty?
          write_result(place[0], place[1], results[Math.min(write_index, results.size - 1)], command)
        end
        write_index += 1
      else
        read_cycle(place, log.value(i))
      end
    end
    execute(command) unless executed
  end

  private def fetch_command(address : UInt16, byte : UInt8, locate : Proc(UInt16, {Int32, Int32}?)) : Int32
    place = locate.call(address)
    return 0 unless place
    command = @vram.commands[place[0] * Vram::PAGE_BYTES + place[1]].to_i
    # In auto mode only CFFm with a non-zero mask is noticed: it starts FULL mode.
    return 0 unless @full || (command & 0xFFF0 == 0xCFF0 && command & 0xF != 0)
    if command >> 12 == 0xF && (command >> 10) & 3 == 0
      table = ((command >> 8) & 3) << 4 | ((command >> 4) & 0xF)
      command = @vram.dynamic[(table << 8 | byte.to_i) & 0x3FFF].to_i
      return 0 if command >> 12 == 0xF
    end
    command
  end

  # --- Data translator ------------------------------------------------------

  # The eight pixels of a byte: set bits take `ink`, clear bits `paper`.
  private def bits(byte : UInt8, ink : UInt16, paper : UInt16) : Octa
    out = Octa.new(0_u16)
    8.times { |i| out[i] = (byte >> (7 - i)) & 1 == 1 ? ink : paper }
    out
  end

  private def read_cycle(place : {Int32, Int32}?, byte : UInt8) : Nil
    @m_prev = @m
    @z_prev = @z
    pixels = Octa.new(0_u16)
    if place
      8.times { |i| pixels[i] = @vram.pixel(place[0], place[1], 7 - i) }
    else
      pixels = bits(byte, Vram::ZX_INK, Vram::ZX_PAPER)
    end

    unless tags?
      @m = pixels
      @z = bits(byte, @set_ink, @set_paper)
      return
    end

    tag, ink, paper = find_tag(pixels)
    if tag == 0
      @m = pixels
      @z = pixels.map { |word| substitute(word, @set_ink, @set_paper, false) }
    else
      ink = substitute(ink, @set_ink, @set_paper, true)
      paper = substitute(paper, @set_ink, @set_paper, true)
      if tag == 0xFFFC
        @set_ink = ink
        @set_paper = paper
        store_active
      end
      @z = bits(byte, ink, paper)
      @m = @z
    end
  end

  # {tag, ink pixel, paper pixel} of a group, or tag 0 when it has none. The
  # tag in the leftmost pixel wins over the one in the rightmost.
  private def find_tag(pixels : Octa) : {UInt16, UInt16, UInt16}
    if pixels[0] == 0xFFFC_u16 || pixels[0] == 0xFFFD_u16
      {pixels[0], pixels[1], pixels[2]}
    elsif pixels[7] == 0xFFFC_u16 || pixels[7] == 0xFFFD_u16
      {pixels[7], pixels[6], pixels[5]}
    else
      {0_u16, 0_u16, 0_u16}
    end
  end

  # Replaces the special codes FFF0 to FFFB (and, when reading memory into Z,
  # ZXPaper and ZXInk) by the colours they stand for.
  private def substitute(word : UInt16, ink : UInt16, paper : UInt16, tag_context : Bool) : UInt16
    case word
    when 0xFFF0_u16..0xFFF7_u16 then @t[7 - (word - 0xFFF0_u16)]
    when 0xFFF8_u16
      tag_context ? paper : Vram::ZX_PAPER
    when 0xFFF9_u16
      tag_context ? ink : Vram::ZX_INK
    when 0xFFFA_u16 then (0x8000 + PIRB_BASE + @pirb_ptr * 2).to_u16
    when 0xFFFB_u16 then (0x8000 + PIRB_BASE + @pirb_ptr * 2 + 1).to_u16
    when Vram::ZX_PAPER
      tag_context ? word : paper
    when Vram::ZX_INK
      tag_context ? word : ink
    else word
    end
  end

  # --- Writing --------------------------------------------------------------

  private def write_result(page : Int32, offset : Int32, octa : Octa, command : Int32) : Nil
    return if protected?(page, offset)
    family = command >> 12
    skip = family != 0 && family != 2 || (command >> 8) & 1 == 0
    extended = @set_ink == Vram::ZX_INK && @set_paper == Vram::ZX_PAPER
    @vram.write_octapixel(page, offset, octa, skip, extended)
  end

  private def protected?(page : Int32, offset : Int32) : Bool
    return false if @protect_mask == 0
    mark = @vram.commands[page * Vram::PAGE_BYTES + offset].to_i
    marked = (mark & 0xFFF0) == PROTECT_TAG || (mark >> 12) == 0xF
    marked && (mark & 0xF) & @protect_mask != 0
  end

  # --- Commands -------------------------------------------------------------

  # Runs `command` once. Returns the octapixels to write, one per write cycle,
  # and whether the command wrote W (a command that does not stops the write).
  private def execute(command : Int32) : {Array(Octa), Bool}
    none = {[] of Octa, false}
    high = command >> 8
    low = command & 0xFF
    case high >> 4
    when 0x0 then smix(high, low)
    when 0x2 then dmix(high, low)
    when 0x5
      case high
      when 0x57 then exchange(low)
      when 0x5F then single_operand(low)
      else           (high & 7) == 0 ? rotate_nibble(high, low) : shift_rotate(high, low)
      end
    when 0x6, 0x7 then set_pixels(high, low)
    when 0xC
      special(command)
      none
    else none
    end
  end

  # Source octapixel of a one-register nibble.
  private def source(nibble : Int32) : Octa
    case nibble
    when 0 then @z
    when 1 then @m
    else        @regs[nibble]
    end
  end

  private def fresh_w : Octa
    Octa.new(Vram::TRANSPARENT)
  end

  private def smix(high : Int32, low : Int32) : {Array(Octa), Bool}
    operation = (high >> 1) & 7
    skip = high & 1 == 0
    destination = low >> 4
    if destination == 0
      src = @x
      destination = low & 0xF
    else
      src = source(low & 0xF)
    end
    to_w = destination <= 1
    current = to_w ? fresh_w : @regs[destination]
    result = mix(operation, current, src, skip)
    if to_w
      {[result], true}
    else
      @regs[destination] = result
      {[] of Octa, false}
    end
  end

  # Pair operands: {high, low} octapixels of a source nibble.
  private def source_pair(nibble : Int32, x_form : Bool) : {Octa, Octa}
    return {@x, @x} if x_form
    case nibble
    when 0 then {@z, @z_prev}
    when 1 then {@m, @m_prev}
    else        {@regs[nibble | 1], @regs[nibble & ~1]}
    end
  end

  private def dmix(high : Int32, low : Int32) : {Array(Octa), Bool}
    operation = (high >> 1) & 7
    skip = high & 1 == 0
    destination = low >> 4
    x_form = destination == 0
    if x_form
      destination = low & 0xF
      src_nibble = 0
    else
      src_nibble = low & 0xF
    end
    src_hi, src_lo = source_pair(src_nibble, x_form)
    to_w = destination <= 1
    if to_w
      first_high = src_nibble > 1 ? src_nibble.odd? : src_nibble == 1
      hi = mix(operation, fresh_w, src_hi, skip)
      lo = mix(operation, fresh_w, src_lo, skip)
      {first_high ? [hi, lo] : [lo, hi], true}
    else
      lo_index = destination & ~1
      alternate = destination.odd? && destination < 10
      store = alternate ? @alt : @regs
      store[lo_index | 1] = mix(operation, store[lo_index | 1], src_hi, skip)
      store[lo_index] = mix(operation, store[lo_index], src_lo, skip)
      {[] of Octa, false}
    end
  end

  # One pixel of a ternary mix: 0 SetPaper, 1 SetInk, 2 anything else.
  private def classify(word : UInt16) : Int32
    return 0 if word == @set_paper
    return 1 if word == @set_ink
    2
  end

  private def mix(operation : Int32, dest : Octa, src : Octa, skip : Bool) : Octa
    out = dest
    8.times do |i|
      s = src[i]
      d = dest[i]
      next if skip && s == Vram::TRANSPARENT
      out[i] = case operation
               when 0 then s
               when 1 then ternary(TERNARY[:imask], d, s)
               when 2 then ternary(TERNARY[:pmask], d, s)
               when 3 then ternary(TERNARY[:xmask], d, s)
               when 4 then ternary(TERNARY[:xback], d, s)
               when 5 then bitwise(d, s) { |a, b| a | b }
               when 6 then bitwise(d, s) { |a, b| a & b }
               else        bitwise(d, s) { |a, b| a ^ b }
               end
    end
    out
  end

  private def ternary(table : String, d : UInt16, s : UInt16) : UInt16
    row = classify(d) * 3 + classify(s)
    case table[row]
    when 'p' then @set_paper
    when 'i' then @set_ink
    when 's' then s
    else          d
    end
  end

  # Bitwise logic on 15-bit colours; the indirect-colour flag is inverted
  # before and after the operation.
  private def bitwise(d : UInt16, s : UInt16, &operation : Int32, Int32 -> Int32) : UInt16
    flag = ~operation.call(~(d >> 15).to_i & 1, ~(s >> 15).to_i & 1) & 1
    ((flag << 15) | (operation.call(d.to_i & 0x7FFF, s.to_i & 0x7FFF) & 0x7FFF)).to_u16
  end

  # set / set#: set one or all pixels of a register to paper, ink, carry or
  # transparent.
  # ameba:disable Metrics/CyclomaticComplexity
  private def set_pixels(high : Int32, low : Int32) : {Array(Octa), Bool}
    value = case (high >> 3) & 3
            when 0 then @set_paper
            when 1 then @set_ink
            when 2 then @regs[2][7]
            else        Vram::TRANSPARENT
            end
    bit = high & 7
    hi = low >> 4
    lo = low & 0xF

    if low == 0
      return {[Octa.new(value)], true}
    elsif hi < 2 && lo < 2
      w = hi == 0 ? @x : (lo == 0 ? @z : @m)
      w = w.dup
      w[7 - bit] = value
      return {[w], true}
    elsif hi == 1
      w = Octa.new(Vram::TRANSPARENT)
      w[7 - bit] = value
      @regs[lo] = replace_pixel(@regs[lo], 7 - bit, value) if lo >= 2
      return {[w], true}
    elsif lo < 2
      w = source(lo).dup
      w[7 - bit] = value
      @regs[hi] = w
      return {[w], true}
    elsif hi == 0
      w = @x.dup
      w[7 - bit] = value
      @regs[lo] = w
      return {[w], true}
    else
      all = Octa.new(value)
      @regs[lo] = all
      @regs[hi] = all
      return {[] of Octa, false}
    end
  end

  # shift/rotate by one pixel.
  private def shift_rotate(high : Int32, low : Int32) : {Array(Octa), Bool}
    right = (high >> 3) & 1 == 1
    incoming = high & 7
    hi = low >> 4
    lo = low & 0xF

    if hi == 0 || lo < 2 || hi == 1
      operand = hi == 0 ? @x : source(lo)
      copy = hi == 0 || hi == 1 ? lo : hi
      w = shift_pixels(operand, right, entering(incoming, operand))
      set_carry(pushed(operand, right))
      @regs[copy] = w if copy >= 2
      {[w], true}
    elsif hi == lo
      operand = @regs[lo]
      shifted = shift_pixels(operand, right, entering(incoming, operand))
      set_carry(pushed(operand, right))
      @regs[lo] = shifted
      {[] of Octa, false}
    else
      high_reg = @regs[hi]
      low_reg = @regs[lo]
      if right
        @regs[hi] = shift_pixels(high_reg, true, entering(incoming, high_reg))
        @regs[lo] = shift_pixels(low_reg, true, pushed(high_reg, true))
        set_carry(pushed(low_reg, true))
      else
        @regs[lo] = shift_pixels(low_reg, false, entering(incoming, low_reg))
        @regs[hi] = shift_pixels(high_reg, false, pushed(low_reg, false))
        set_carry(pushed(high_reg, false))
      end
      {[] of Octa, false}
    end
  end

  # The pixel a shift pushes out of a register.
  private def pushed(octa : Octa, right : Bool) : UInt16
    right ? octa[7] : octa[0]
  end

  private def entering(incoming : Int32, octa : Octa) : UInt16
    case incoming
    when 1 then @set_ink
    when 2 then @set_paper
    when 3 then Vram::TRANSPARENT
    when 4 then @regs[2][7]
    when 5 then octa[0]
    else        octa[7]
    end
  end

  private def set_carry(word : UInt16) : Nil
    @regs[2] = replace_pixel(@regs[2], 7, word)
  end

  private def shift_pixels(octa : Octa, right : Bool, entering : UInt16) : Octa
    out = Octa.new(0_u16)
    if right
      out[0] = entering
      7.times { |i| out[i + 1] = octa[i] }
    else
      7.times { |i| out[i] = octa[i + 1] }
      out[7] = entering
    end
    out
  end

  private def replace_pixel(octa : Octa, index : Int32, word : UInt16) : Octa
    octa = octa.dup
    octa[index] = word
    octa
  end

  # rld / rrd: rotation by four pixels through a carry register.
  private def rotate_nibble(high : Int32, low : Int32) : {Array(Octa), Bool}
    right = (high >> 3) & 1 == 1
    carry_nibble = low >> 4
    operand_nibble = low & 0xF
    from_x = carry_nibble == 0
    if from_x
      operand_nibble, carry_nibble = carry_nibble, operand_nibble
    end
    operand = from_x ? @x : source(operand_nibble)
    carry = @regs[carry_nibble]
    new_operand = operand.dup
    new_carry = carry.dup
    4.times do |i|
      if right
        new_operand[i] = carry[4 + i]
        new_operand[4 + i] = operand[i]
        new_carry[4 + i] = operand[4 + i]
      else
        new_operand[i] = operand[4 + i]
        new_operand[4 + i] = carry[4 + i]
        new_carry[4 + i] = operand[i]
      end
    end
    @regs[carry_nibble] = new_carry if carry_nibble >= 2
    if from_x || operand_nibble < 2
      {[new_operand], true}
    else
      @regs[operand_nibble] = new_operand
      {[] of Octa, false}
    end
  end

  # ex: exchange of registers, pairs, alternative pairs, or with memory.
  # ameba:disable Metrics/CyclomaticComplexity
  private def exchange(low : Int32) : {Array(Octa), Bool}
    a = low >> 4
    b = low & 0xF
    if a == b
      {1, 2, 4, 8}.each_with_index do |bit, k|
        next unless a & bit != 0
        lo_index = 2 + 2 * k
        @regs[lo_index], @alt[lo_index] = @alt[lo_index], @regs[lo_index]
        @regs[lo_index + 1], @alt[lo_index + 1] = @alt[lo_index + 1], @regs[lo_index + 1]
      end
      return {[] of Octa, false}
    end

    if a == 0 || b < 2
      register = a == 0 ? b : a
      return {[] of Octa, false} if register < 2
      if register.odd? && register > 2
        old_high = @regs[register]
        old_low = @regs[register - 1]
        @regs[register] = a == 0 ? @x : @m
        @regs[register - 1] = a == 0 ? @x : @m_prev
        {[old_high, old_low], true}
      else
        old = @regs[register]
        @regs[register] = a == 0 ? @x : source(b)
        {[old], true}
      end
    elsif a < b
      swap_pair(a, b)
      {[] of Octa, false}
    else
      @regs[a], @regs[b] = @regs[b], @regs[a]
      {[] of Octa, false}
    end
  end

  private def swap_pair(a : Int32, b : Int32) : Nil
    a_low = a & ~1
    b_low = b & ~1
    @regs[a_low], @regs[b_low] = @regs[b_low], @regs[a_low]
    @regs[a_low | 1], @regs[b_low | 1] = @regs[b_low | 1], @regs[a_low | 1]
  end

  # swip, rip, rev and stras.
  private def single_operand(low : Int32) : {Array(Octa), Bool}
    operand = low & 0xF
    case low >> 4
    when 0
      @regs[operand] = random_octa if operand >= 2
      {[] of Octa, false}
    when 0xC
      w = reverse(source_or_x(operand))
      return {[w], true} if operand < 2
      @regs[operand] = w
      {[] of Octa, false}
    when 0xF
      @t = source_or_x(operand)
      {[] of Octa, false}
    else
      swip(low >> 4, source_or_x(operand), operand)
    end
  end

  private def source_or_x(nibble : Int32) : Octa
    nibble == 0 ? @z : source(nibble)
  end

  private def random_octa : Octa
    out = Octa.new(0_u16)
    8.times { |i| out[i] = @random.next_bool ? @set_ink : @set_paper }
    out
  end

  private def reverse(octa : Octa) : Octa
    out = Octa.new(0_u16)
    8.times { |i| out[i] = octa[7 - i] }
    out
  end

  # swip: swap ink and paper, replacing other pixels as the nibble asks.
  private def swip(nibble : Int32, octa : Octa, operand : Int32) : {Array(Octa), Bool}
    paper_to_ink = nibble & 1 != 0
    ink_to_paper = nibble & 2 != 0
    other = (nibble >> 2) & 3
    out = octa.map do |word|
      if word == @set_paper
        paper_to_ink ? @set_ink : word
      elsif word == @set_ink
        ink_to_paper ? @set_paper : word
      else
        case other
        when 1 then @set_ink
        when 2 then @set_paper
        else        word
        end
      end
    end
    if operand >= 2
      @regs[operand] = out
      {[] of Octa, false}
    else
      {[out], true}
    end
  end

  # --- Service commands -----------------------------------------------------

  # ameba:disable Metrics/CyclomaticComplexity
  private def special(command : Int32) : Nil
    tag_control = (command >> 10) & 3
    move = (command >> 8) & 3
    if move != 3
      if tag_control == 3
        palette_load(paper_ref(command >> 4 & 0xF), ink_ref(command & 0xF), command >> 8 & 3)
      else
        shift_active(move)
        @set_paper = @vram.active_paper_ref[command >> 4 & 0xF]
        @set_ink = @vram.active_ink_ref[command & 0xF]
        finish_active(tag_control)
      end
      return
    end

    kind = (command >> 6) & 3
    step = (command >> 4) & 3
    number = command & 0xF
    if step == 3
      service(tag_control, kind, number)
      return
    end

    if tag_control == 3
      palette_special(kind, step, number)
      return
    end

    shift_active(step)
    case kind
    when 2 then @set_paper = @vram.active_paper_ref[number]
    when 1 then @set_ink = @vram.active_ink_ref[number]
    when 0 then load_from_register(@regs[number])
    else
      case number
      when 0xA then load_pointer(false)
      when 0xB then load_pointer(true)
      when 0xC
        @set_paper = @vram.border_ref[8]
        @set_ink = @vram.border_ref[9]
      when 0xD
        @set_paper = @vram.border_ref[10]
        @set_ink = @vram.border_ref[11]
      when 0xE
      when 0xF
        previous = (@acrb_ptr - 1) % ACRB_SIZE
        @set_paper = @acrb_paper[previous]
        @set_ink = @acrb_ink[previous]
      else
        load_from_register(@alt[number])
      end
    end
    finish_active(tag_control)
  end

  private def paper_ref(n : Int32) : UInt16
    @vram.active_paper_ref[n]
  end

  private def ink_ref(n : Int32) : UInt16
    @vram.active_ink_ref[n]
  end

  private def shift_active(move : Int32) : Nil
    return if move == 0 || move == 3
    store_active
    @acrb_ptr = (@acrb_ptr + (move == 1 ? 1 : -1)) % ACRB_SIZE
    load_active
  end

  private def finish_active(tag_control : Int32) : Nil
    store_active
    case tag_control
    when 0 then @acrb_tags[@acrb_ptr] = true
    when 2 then @acrb_tags[@acrb_ptr] = false
    end
  end

  # Colours from a register: a tag group, or an attribute spelt in pixels.
  private def load_from_register(octa : Octa) : Nil
    @set_paper, @set_ink = register_colours(octa)
  end

  private def register_colours(octa : Octa) : {UInt16, UInt16}
    tag, ink, paper = find_tag(octa)
    if tag != 0
      return {substitute(paper, @set_ink, @set_paper, true), substitute(ink, @set_ink, @set_paper, true)}
    end
    attr = 0
    8.times { |i| attr |= 1 << (7 - i) if octa[i] == Vram::ZX_INK }
    bright = (attr & 0x40) != 0 ? 8 : 0
    {@vram.active_paper_ref[((attr >> 3) & 7) | bright], @vram.active_ink_ref[(attr & 7) | bright]}
  end

  private def load_pointer(reversed : Bool) : Nil
    paper = (0x8000 + PIRB_BASE + @pirb_ptr * 2).to_u16
    ink = (0x8000 + PIRB_BASE + @pirb_ptr * 2 + 1).to_u16
    @set_paper, @set_ink = reversed ? {ink, paper} : {paper, ink}
  end

  private def palette_load(paper : UInt16, ink : UInt16, move : Int32) : Nil
    put_palette(paper, ink)
    shift_palette(move)
  end

  private def put_palette(paper : UInt16, ink : UInt16) : Nil
    return if paper & 0x8000 != 0 || ink & 0x8000 != 0
    n = PIRB_BASE + @pirb_ptr * 2
    @vram.palette[n] = paper
    @vram.palette[n + 1] = ink
    @vram.palette[0x8000 + n] = paper
    @vram.palette[0x8000 + n + 1] = ink
  end

  private def shift_palette(move : Int32) : Nil
    return if move == 0 || move == 3
    @pirb_ptr = (@pirb_ptr + (move == 1 ? 1 : -1)) % PIRB_SLOTS
  end

  private def palette_special(kind : Int32, step : Int32, number : Int32) : Nil
    case kind
    when 2 then put_palette(@vram.active_paper_ref[number], @set_ink)
    when 1 then put_palette(@set_paper, @vram.active_ink_ref[number])
    when 0
      put_palette(*register_colours(@regs[number]))
    else
      case number
      when 0xE then put_palette(@set_paper, @set_ink)
      when 0xF then put_palette(@acrb_paper[(@acrb_ptr - 1) % ACRB_SIZE], @acrb_ink[(@acrb_ptr - 1) % ACRB_SIZE])
      else          put_palette(*register_colours(@alt[number]))
      end
    end
    shift_palette(step)
  end

  # C33m (a protection mark, no action), CFFm (the general protection mask)
  # and C330 (auto mode).
  private def service(tag_control : Int32, kind : Int32, number : Int32) : Nil
    if tag_control == 0 && kind == 0
      @full = false if number == 0
    elsif tag_control == 3 && kind == 3
      @protect_mask = number
      @full = true if !@full && number != 0
    end
  end
end
