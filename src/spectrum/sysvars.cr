# Reads and decodes the ZX Spectrum BASIC system variables.
#
# Sysvars live at $5C00-$5CB5 in 48K (and in slot 1 page 5 on 128K), and
# they describe the BASIC interpreter's state: where the program/variables
# live in RAM, the current line being executed, last error, RAMTOP, etc.
#
# Useful when debugging tape loaders that hand off from BASIC to machine
# code (e.g. `GOTO PEEK 23627 + 256 * PEEK 23628` redirects via VARS).
# Two snapshots taken at the same logical point on different machines can
# be diffed to find why a loader works on one but not the other.

module Spectrum::Sysvars
  # (addr, size_in_bytes, name, comment)
  ENTRIES = [
    {0x5C3A_u16, 1, "ERR_NR", "Last error number minus one (0xFF = no error)"},
    {0x5C3B_u16, 1, "FLAGS", "Various BASIC flags"},
    {0x5C3D_u16, 2, "ERR_SP", "Stack pointer to error return address"},
    {0x5C3F_u16, 2, "LIST_SP", "Address of return-stack save (LIST/AUTO)"},
    {0x5C41_u16, 1, "MODE", "Edit mode (0=KLC, 1=E, 2=G)"},
    {0x5C42_u16, 2, "NEWPPC", "Line to be jumped to"},
    {0x5C44_u16, 1, "NSPPC", "Statement number within line"},
    {0x5C45_u16, 2, "PPC", "Line currently being executed"},
    {0x5C47_u16, 1, "SUBPPC", "Statement number within current line"},
    {0x5C48_u16, 1, "BORDCR", "Border colour * 8 + paper/ink for lower screen"},
    {0x5C49_u16, 2, "E_PPC", "Number of current line in editor"},
    {0x5C4B_u16, 2, "VARS", "Address of variables area"},
    {0x5C4D_u16, 2, "DEST", "Address of last assigned variable"},
    {0x5C4F_u16, 2, "CHANS", "Address of channels area"},
    {0x5C51_u16, 2, "CURCHL", "Address of current channel data"},
    {0x5C53_u16, 2, "PROG", "Address of BASIC program (start)"},
    {0x5C55_u16, 2, "NXTLIN", "Address of next line to interpret"},
    {0x5C57_u16, 2, "DATADD", "Address of last DATA item read"},
    {0x5C59_u16, 2, "E_LINE", "Address of edit line / command line"},
    {0x5C5B_u16, 2, "K_CUR", "Address of cursor in edit line"},
    {0x5C5D_u16, 2, "CH_ADD", "Address of next character interpreter scans"},
    {0x5C5F_u16, 2, "X_PTR", "Address of CH_ADD when error happened"},
    {0x5C61_u16, 2, "WORKSP", "Address of workspace"},
    {0x5C63_u16, 2, "STKBOT", "Address of calculator stack bottom"},
    {0x5C65_u16, 2, "STKEND", "Address of end of calculator stack"},
    {0x5C67_u16, 1, "BREG", "B register for calc stack"},
    {0x5C68_u16, 2, "MEM", "Address of calculator memory"},
    {0x5C6A_u16, 1, "FLAGS2", "More BASIC flags"},
    {0x5C6B_u16, 1, "DF_SZ", "Number of lines in lower screen"},
    {0x5C6C_u16, 2, "S_TOP", "Number of top BASIC line in editor"},
    {0x5C6E_u16, 2, "OLDPPC", "Line for CONTINUE"},
    {0x5C70_u16, 1, "OSPPC", "Statement for CONTINUE"},
    {0x5C71_u16, 1, "FLAGX", "INPUT/edit mode flags"},
    {0x5C72_u16, 2, "STRLEN", "Length of assigned string"},
    {0x5C74_u16, 2, "T_ADDR", "Address of next syntax check item"},
    {0x5C76_u16, 2, "SEED", "RND seed"},
    {0x5C78_u16, 3, "FRAMES", "Frame counter (24-bit)"},
    {0x5C7B_u16, 2, "UDG", "Address of user-defined graphics"},
    {0x5C7D_u16, 2, "COORDS", "Last PLOT coordinates"},
    {0x5C7F_u16, 1, "P_POSN", "Printer column position"},
    {0x5C80_u16, 2, "PR_CC", "Printer buffer current column address"},
    {0x5C82_u16, 2, "ECHO_E", "Lower-screen edit echo position"},
    {0x5C84_u16, 2, "DF_CC", "Display file current character address"},
    {0x5C86_u16, 2, "DF_CCL", "Display file current character (lower screen)"},
    {0x5C88_u16, 2, "S_POSN", "Print column/row positions"},
    {0x5C8A_u16, 2, "S_POSNL", "Print position (lower screen)"},
    {0x5C8C_u16, 1, "SCR_CT", "Scroll counter"},
    {0x5C8D_u16, 1, "ATTR_P", "Permanent attribute"},
    {0x5C8E_u16, 1, "MASK_P", "Permanent attribute mask"},
    {0x5C8F_u16, 1, "ATTR_T", "Temporary attribute"},
    {0x5C90_u16, 1, "MASK_T", "Temporary attribute mask"},
    {0x5C91_u16, 1, "P_FLAG", "More flags"},
    {0x5CB2_u16, 2, "RAMTOP", "Address of last byte of BASIC RAM (P-RAMT - 1)"},
    {0x5CB4_u16, 2, "P_RAMT", "Address of last byte of physical RAM"},
  ]

  # Reads one named sysvar by index into ENTRIES. Returns the value (1, 2,
  # or 3 byte little-endian) and the metadata.
  def self.read(memory, addr : UInt16, size : Int32) : UInt32
    case size
    when 1
      memory.read(addr).to_u32
    when 2
      memory.read(addr).to_u32 | (memory.read((addr &+ 1).to_u16).to_u32 << 8)
    when 3
      memory.read(addr).to_u32 |
        (memory.read((addr &+ 1).to_u16).to_u32 << 8) |
        (memory.read((addr &+ 2).to_u16).to_u32 << 16)
    else
      raise ArgumentError.new("Unsupported sysvar size: #{size}")
    end
  end

  # Returns a tuple of (name, addr, value, comment) for every known sysvar,
  # snapshotted from the supplied memory at the moment of the call.
  def self.snapshot(memory) : Array({String, UInt16, UInt32, String})
    ENTRIES.map do |entry|
      addr, size, name, comment = entry
      {name, addr, read(memory, addr, size), comment}
    end
  end
end
