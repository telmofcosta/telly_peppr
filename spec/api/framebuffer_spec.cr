require "spec"
require "../../src/api/framebuffer"

describe Api::Framebuffer do
  describe ".blend_into" do
    it "averages each byte 50/50" do
      cur = Bytes[10, 20, 200]
      prev = Bytes[20, 40, 100]
      dst = Bytes.new(3)
      Api::Framebuffer.blend_into(cur, prev, dst)
      dst.should eq(Bytes[15, 30, 150])
    end

    it "raises on size mismatch" do
      expect_raises(Exception, /size mismatch/) do
        Api::Framebuffer.blend_into(Bytes[1, 2], Bytes[1, 2, 3], Bytes.new(2))
      end
    end
  end

  describe ".interlace_into" do
    # 1 pixel/row (row_bytes = 3), 4 rows. Even rows come from even_src,
    # odd rows from odd_src.
    it "takes even rows from even_src and odd rows from odd_src" do
      even_src = Bytes[10, 10, 10, 11, 11, 11, 12, 12, 12, 13, 13, 13]
      odd_src = Bytes[20, 20, 20, 21, 21, 21, 22, 22, 22, 23, 23, 23]
      dst = Bytes.new(12)
      Api::Framebuffer.interlace_into(even_src, odd_src, dst, 3)
      # each output row keeps its own row index; row0<-even[0], row1<-odd[1],
      # row2<-even[2], row3<-odd[3]
      dst.should eq(Bytes[10, 10, 10, 21, 21, 21, 12, 12, 12, 23, 23, 23])
    end

    it "raises on a size mismatch" do
      expect_raises(Exception, /size mismatch/) do
        Api::Framebuffer.interlace_into(Bytes[1, 2, 3], Bytes[1, 2, 3], Bytes.new(6), 3)
      end
    end

    it "raises when the buffer is not a whole number of rows" do
      expect_raises(Exception, /ragged rows/) do
        Api::Framebuffer.interlace_into(Bytes.new(7), Bytes.new(7), Bytes.new(7), 3)
      end
    end
  end
end
