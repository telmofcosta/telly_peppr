require "spec"
require "../../src/gui/core/ui_scale"

describe Gui::UiScale do
  it "offers 100% to 200% in steps of 25" do
    Gui::UiScale::CHOICES.should eq([100, 125, 150, 175, 200])
  end

  it "reads a saved size that is one of the choices" do
    Gui::UiScale.parse("150").should eq(150)
  end

  it "follows the display for a saved size that is not one of the choices, or not a number" do
    Gui::UiScale.parse("130").should be_nil
    Gui::UiScale.parse("display").should be_nil
    Gui::UiScale.parse("").should be_nil
  end

  it "gives sizes unchanged at 100%, before any scale is set" do
    Gui::UiScale.px(16_f32).should eq(16_f32)
  end
end
