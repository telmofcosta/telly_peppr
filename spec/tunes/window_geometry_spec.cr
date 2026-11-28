require "spec"
require "../../src/tunes_gui/window_geometry"

private alias Rect = TunesGui::WindowGeometry::Rect

# A monitor whose work area starts below a menu bar, and is not at the origin.
private AREA = Rect.new(100, 25, 1920, 1055)

describe TunesGui::WindowGeometry do
  describe ".fit" do
    it "keeps a saved rectangle that already fits" do
      saved = Rect.new(300, 200, 1100, 760)
      TunesGui::WindowGeometry.fit(saved, AREA, 1100, 760).should eq(saved)
    end

    it "centres a default-size window when nothing is saved" do
      TunesGui::WindowGeometry.fit(nil, AREA, 1100, 760).should eq(Rect.new(100 + 410, 25 + 147, 1100, 760))
    end

    it "makes the default window no bigger than the work area" do
      small = Rect.new(0, 0, 800, 600)
      TunesGui::WindowGeometry.fit(nil, small, 1100, 760).should eq(Rect.new(0, 0, 800, 600))
    end

    it "moves a window that hangs off the right and bottom edges back inside" do
      saved = Rect.new(1800, 1000, 600, 400)
      fitted = TunesGui::WindowGeometry.fit(saved, AREA, 1100, 760)
      fitted.should eq(Rect.new(100 + 1920 - 600, 25 + 1055 - 400, 600, 400))
    end

    it "moves a window that is left of or above the area to its top left corner" do
      saved = Rect.new(-500, -300, 600, 400)
      TunesGui::WindowGeometry.fit(saved, AREA, 1100, 760).should eq(Rect.new(100, 25, 600, 400))
    end

    it "shrinks a window bigger than the work area" do
      saved = Rect.new(0, 0, 4000, 3000)
      TunesGui::WindowGeometry.fit(saved, AREA, 1100, 760).should eq(Rect.new(100, 25, 1920, 1055))
    end

    it "does not let a saved window be smaller than the minimum" do
      saved = Rect.new(300, 200, 10, 10)
      fitted = TunesGui::WindowGeometry.fit(saved, AREA, 1100, 760)
      {fitted.w, fitted.h}.should eq({320, 240})
    end

    it "copes with a work area smaller than the minimum" do
      tiny = Rect.new(0, 0, 200, 100)
      TunesGui::WindowGeometry.fit(Rect.new(50, 50, 600, 400), tiny, 1100, 760).should eq(Rect.new(0, 0, 200, 100))
    end
  end
end
