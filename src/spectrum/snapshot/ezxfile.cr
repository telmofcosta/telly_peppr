# .EZX (EmuZWin) snapshot loader: puts the registers, border, RAM and paging
# of an unpacked package (see Spec256::Ezx) into a machine. The colour it
# carries is Spec256's business; ROM images in the file are not used.
module Spectrum::Snapshot::EzxFile
  # Loads `image` into the 48K or the 128K / +2.
  def self.apply(image : Spectrum::Spec256::Ezx::Image, cpu : Z80::CPU, ula : Spectrum::ULA::ULA48K,
                 memory : Spectrum::Memory::RamMapped) : Nil
    if memory.is_a?(Spectrum::Memory::Memory128K)
      image.ram.each_with_index { |bank, page| bank.copy_to(memory.ram_pages[page]) }
      memory.reset_paging
      memory.write_port_7ffd(image.bank_c000 | (image.video_bank << 3) | (image.rom_select << 4))
    else
      pages = memory.ram_pages[0]
      [5, 2, image.bank_c000.to_i].each_with_index do |bank, position|
        image.ram[bank].copy_to(pages[position * 0x4000, 0x4000])
      end
    end

    cpu.af = image.af
    cpu.bc = image.bc
    cpu.de = image.de
    cpu.hl = image.hl
    cpu.ix = image.ix
    cpu.iy = image.iy
    cpu.a_shadow = (image.af_alt >> 8).to_u8
    cpu.f_shadow = image.af_alt.to_u8!
    cpu.b_shadow = (image.bc_alt >> 8).to_u8
    cpu.c_shadow = image.bc_alt.to_u8!
    cpu.d_shadow = (image.de_alt >> 8).to_u8
    cpu.e_shadow = image.de_alt.to_u8!
    cpu.h_shadow = (image.hl_alt >> 8).to_u8
    cpu.l_shadow = image.hl_alt.to_u8!
    cpu.pc = image.pc
    cpu.sp = image.sp
    cpu.i = image.i
    cpu.r = image.r
    cpu.iff1 = image.iff1?
    cpu.iff2 = image.iff2?
    cpu.im = image.im
    cpu.halted = false
    ula.border_color = image.border
  end
end
