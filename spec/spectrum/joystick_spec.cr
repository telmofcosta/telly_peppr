require "spec"
require "../../src/spectrum"

private def make_setup : {Spectrum::Input::Joystick, Spectrum::ULA::ULA48K}
  rom = Bytes.new(0x4000, 0_u8)
  memory = Spectrum::Memory::Memory48K.new(rom)
  ula = Spectrum::ULA::ULA48K.new(memory)
  joy = Spectrum::Input::Joystick.new(ula)
  {joy, ula}
end

private def host(*, up = false, down = false, left = false, right = false, fire = false)
  Spectrum::Input::Joystick::HostInput.new(
    up: up, down: down, left: left, right: right, fire: fire)
end

describe Spectrum::Input::Joystick do
  describe "Kempston" do
    it "is enabled by default and sets kempston bits active-high" do
      joy, ula = make_setup
      ula.kempston_enabled?.should be_true

      joy.update(host(right: true, fire: true))
      ula.kempston_state.should eq(
        Spectrum::Input::Joystick::KEMPSTON_RIGHT | Spectrum::Input::Joystick::KEMPSTON_FIRE)

      joy.update(host(left: true, up: true))
      ula.kempston_state.should eq(
        Spectrum::Input::Joystick::KEMPSTON_LEFT | Spectrum::Input::Joystick::KEMPSTON_UP)
    end

    it "responds on port 0x1F when enabled" do
      joy, ula = make_setup
      joy.update(host(right: true))
      ula.read(0x1F_u16).should eq(Spectrum::Input::Joystick::KEMPSTON_RIGHT)
    end

    it "responds on A5-low ports (loose decoding: 0x1F, 0x5F)" do
      joy, ula = make_setup
      joy.update(host(fire: true))
      ula.read(0x1F_u16).should eq(Spectrum::Input::Joystick::KEMPSTON_FIRE)
      ula.read(0x5F_u16).should eq(Spectrum::Input::Joystick::KEMPSTON_FIRE)
    end

    it "does not respond on A5-high ports (0x3F, 0x7F, 0xFF)" do
      joy, ula = make_setup
      joy.update(host(fire: true))
      # A5 set - Kempston decode misses; the read falls through to the
      # floating bus path (no CPU wired → 0xFF).
      ula.read(0x3F_u16).should eq(0xFF_u8)
      ula.read(0x7F_u16).should eq(0xFF_u8)
      ula.read(0xFF_u16).should eq(0xFF_u8)
    end

    it "returns 0 on Kempston port when no buttons held" do
      joy, ula = make_setup
      joy.update(host)
      ula.read(0x1F_u16).should eq(0_u8)
    end

    it "stops responding when Kempston is disabled" do
      joy, ula = make_setup
      joy.update(host(right: true))
      joy.enabled = [] of Spectrum::Input::Joystick::Type
      ula.kempston_enabled?.should be_false
      # With Kempston disabled, port 0x1F falls through to the
      # floating-bus path (no CPU wired → 0xFF).
      ula.read(0x1F_u16).should eq(0xFF_u8)
    end
  end

  describe "Sinclair 1" do
    it "presses keys 6/7/9/8/0 (row 4) for left/right/up/down/fire" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Sinclair1]

      joy.update(host(left: true))
      # Key "6" = row 4 bit 4 (active low when pressed)
      (ula.read(0xEFFE_u16) & 0x10_u8).should eq(0_u8)

      joy.update(host(right: true))
      # Key "7" = row 4 bit 3
      (ula.read(0xEFFE_u16) & 0x08_u8).should eq(0_u8)

      joy.update(host(up: true))
      # Key "9" = row 4 bit 1
      (ula.read(0xEFFE_u16) & 0x02_u8).should eq(0_u8)

      joy.update(host(down: true))
      # Key "8" = row 4 bit 2
      (ula.read(0xEFFE_u16) & 0x04_u8).should eq(0_u8)

      joy.update(host(fire: true))
      # Key "0" = row 4 bit 0
      (ula.read(0xEFFE_u16) & 0x01_u8).should eq(0_u8)
    end

    it "releases the bit when the direction is released" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Sinclair1]
      joy.update(host(left: true))
      joy.update(host)
      ula.read(0xEFFE_u16).should eq(0xFF_u8)
    end
  end

  describe "Sinclair 2" do
    it "presses keys 1/2/4/3/5 (row 3) for left/right/up/down/fire" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Sinclair2]

      joy.update(host(left: true))
      # Key "1" = row 3 bit 0
      (ula.read(0xF7FE_u16) & 0x01_u8).should eq(0_u8)

      joy.update(host(right: true))
      # Key "2" = row 3 bit 1
      (ula.read(0xF7FE_u16) & 0x02_u8).should eq(0_u8)

      joy.update(host(up: true))
      # Key "4" = row 3 bit 3
      (ula.read(0xF7FE_u16) & 0x08_u8).should eq(0_u8)

      joy.update(host(down: true))
      # Key "3" = row 3 bit 2
      (ula.read(0xF7FE_u16) & 0x04_u8).should eq(0_u8)

      joy.update(host(fire: true))
      # Key "5" = row 3 bit 4
      (ula.read(0xF7FE_u16) & 0x10_u8).should eq(0_u8)
    end
  end

  describe "Cursor" do
    it "presses keys 5/8/7/6/0 for left/right/up/down/fire" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Cursor]

      joy.update(host(left: true))
      # "5" = row 3 bit 4
      (ula.read(0xF7FE_u16) & 0x10_u8).should eq(0_u8)

      joy.update(host(right: true))
      # "8" = row 4 bit 2
      (ula.read(0xEFFE_u16) & 0x04_u8).should eq(0_u8)

      joy.update(host(up: true))
      # "7" = row 4 bit 3
      (ula.read(0xEFFE_u16) & 0x08_u8).should eq(0_u8)

      joy.update(host(down: true))
      # "6" = row 4 bit 4
      (ula.read(0xEFFE_u16) & 0x10_u8).should eq(0_u8)

      joy.update(host(fire: true))
      # "0" = row 4 bit 0
      (ula.read(0xEFFE_u16) & 0x01_u8).should eq(0_u8)
    end

    it "co-presses Caps Shift while any direction is held" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Cursor]
      joy.update(host(right: true))
      # Caps Shift = row 0 bit 0
      (ula.read(0xFEFE_u16) & 0x01_u8).should eq(0_u8)
      # Fire alone does not press Caps Shift.
      joy.update(host(fire: true))
      (ula.read(0xFEFE_u16) & 0x01_u8).should eq(0x01_u8)
    end
  end

  describe "two-mask matrix" do
    it "preserves physical keypresses when joystick releases the same bit" do
      joy, ula = make_setup
      joy.enabled = [Spectrum::Input::Joystick::Type::Sinclair1]
      # User physically holds "9" (row 4 bit 1).
      ula.key_down(4, 1)
      # Sinclair 1 Up also targets row 4 bit 1.
      joy.update(host(up: true))
      (ula.read(0xEFFE_u16) & 0x02_u8).should eq(0_u8)
      # Release joystick - physical key is still down.
      joy.update(host)
      (ula.read(0xEFFE_u16) & 0x02_u8).should eq(0_u8)
      # Now release the physical key.
      ula.key_up(4, 1)
      (ula.read(0xEFFE_u16) & 0x02_u8).should eq(0x02_u8)
    end
  end

  describe "multiple types active simultaneously" do
    it "drives Kempston port AND Sinclair 2 matrix from one HostInput" do
      joy, ula = make_setup
      joy.enabled = [
        Spectrum::Input::Joystick::Type::Kempston,
        Spectrum::Input::Joystick::Type::Sinclair2,
      ]
      joy.update(host(left: true, fire: true))

      # Kempston bits active-high.
      ula.kempston_state.should eq(
        Spectrum::Input::Joystick::KEMPSTON_LEFT | Spectrum::Input::Joystick::KEMPSTON_FIRE)

      # Sinclair 2 left = "1" (row 3 bit 0), fire = "5" (row 3 bit 4).
      v = ula.read(0xF7FE_u16)
      (v & 0x01_u8).should eq(0_u8)
      (v & 0x10_u8).should eq(0_u8)
    end
  end

  describe "release_all" do
    it "clears Kempston bits and the joy matrix in one step" do
      joy, ula = make_setup
      joy.enabled = [
        Spectrum::Input::Joystick::Type::Kempston,
        Spectrum::Input::Joystick::Type::Sinclair1,
      ]
      joy.update(host(left: true, fire: true))
      ula.kempston_state.should_not eq(0_u8)

      joy.release_all
      ula.kempston_state.should eq(0_u8)
      ula.read(0xEFFE_u16).should eq(0xFF_u8)
    end
  end
end
