# A loaded ULAX game: the video memory and the point machine that keeps it in
# step with the Z80.
class Spectrum::Ulax::State
  getter vram : Vram
  getter machine : PointMachine
  getter warnings : Array(String)

  # The general memory-protection mask a loaded driver starts with: the dux
  # files mark addresses with C333, which only protects when this overlaps.
  PROTECT_MASK = 3

  def initialize(@vram : Vram, @warnings : Array(String) = [] of String)
    @machine = PointMachine.new(@vram)
    @log = Spectrum::Spec256::AccessLog.new
    @probe = nil.as(Spectrum::Spec256::ProbeCPU?)
    @master = nil.as(Z80::CPU?)
    @memory = nil.as(Spectrum::Memory::RamMapped?)
    @locate = nil.as(Proc(UInt16, {Int32, Int32}?)?)
  end

  # Starts following `cpu`. `run_instruction` must then be called before each
  # step of the real CPU.
  def attach(cpu : Z80::CPU, memory : Spectrum::Memory::RamMapped,
             ula : Spectrum::ULA::ULA48K) : Nil
    @master = cpu
    @memory = memory
    probe_bus = Spectrum::Spec256::ProbeBus.new(memory, @log)
    probe = Spectrum::Spec256::ProbeCPU.new(memory: probe_bus,
      io: Spectrum::Spec256::ProbeIO.new(->(port : UInt16) { ula.peek(port) }, @log))
    probe_bus.cpu = probe
    @probe = probe
    @locate = ->(address : UInt16) : {Int32, Int32}? { State.locate(memory, address) }
  end

  def run_instruction : Nil
    master = @master
    probe = @probe
    memory = @memory
    locate = @locate
    return unless master && probe && memory && locate
    Spectrum::Spec256::Shadow.copy_registers(master, probe)
    @log.clear
    @log.basic_rom = memory.basic_rom_active?
    probe.step
    @machine.run(@log, locate)
  end

  # {page, offset} of a Z80 address in the ZX-128 page numbering the ULAX
  # uses: RAM pages 0-7, ROM 8 and 9.
  def self.locate(memory : Spectrum::Memory::RamMapped, address : UInt16) : {Int32, Int32}?
    ram = memory.ram_offset(address)
    if ram < 0
      {8, address.to_i & 0x3FFF}
    elsif memory.ram_pages.size == 1
      Dux.locate(0, ram + 0x4000, 0)
    else
      {ram // Vram::PAGE_BYTES, ram % Vram::PAGE_BYTES}
    end
  end

  # Builds the video memory of the machine as it is now (every RAM byte as if
  # written by a plain Spectrum), then applies the .dux text.
  def self.from_dux(text : String, memory : Spectrum::Memory::RamMapped) : State
    vram = Vram.new
    pages = memory.ram_pages
    if pages.size == 1
      bytes = pages[0]
      {5, 2, 0}.each_with_index do |page, k|
        vram.load_ram_page(page, bytes[k * Vram::PAGE_BYTES, Vram::PAGE_BYTES])
      end
    else
      pages.each_with_index { |bytes, page| vram.load_ram_page(page, bytes) }
    end
    dux = Dux.new(vram)
    dux.load(text)
    state = new(vram, dux.warnings)
    state.machine.full = true
    state.machine.protect_mask = PROTECT_MASK
    state
  end

  def self.load(path : String, memory : Spectrum::Memory::RamMapped) : State
    from_dux(File.read(path, encoding: "ISO-8859-1"), memory)
  end

  # RGB24 of the 352x256 raster of the screen page in `screen_page` (5 or 7).
  def render(screen_page : Int32, flash : Bool, border : {UInt8, UInt8, UInt8}) : Bytes
    Renderer.render(@vram, screen_page == 7 ? 1 : 0, flash, border)
  end
end
