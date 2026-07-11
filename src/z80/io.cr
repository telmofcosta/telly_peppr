abstract class Z80::IOBus
  abstract def read(port : UInt16) : UInt8
  abstract def write(port : UInt16, value : UInt8) : Nil

  # Optional debugger hooks for IO accesses. When set, concrete subclasses
  # invoke them at the top of read/write. Default nil.
  property on_io_read : Proc(UInt16, Nil)? = nil
  property on_io_write : Proc(UInt16, UInt8, Nil)? = nil
end

class Z80::NullIO < Z80::IOBus
  def read(port : UInt16) : UInt8
    @on_io_read.try &.call(port)
    0xFF_u8
  end

  def write(port : UInt16, value : UInt8) : Nil
    @on_io_write.try &.call(port, value)
  end
end
