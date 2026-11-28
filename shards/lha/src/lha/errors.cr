module LHA
  # Base class of every error this library raises.
  class Error < Exception
  end

  # The bytes are not an LHA archive, or an archive header is damaged or cut short.
  class FormatError < Error
  end

  # A header level or compression method this library does not implement.
  class UnsupportedError < Error
  end

  # The compressed data is damaged, or does not match the CRC-16 of the entry.
  class DataError < Error
  end
end
