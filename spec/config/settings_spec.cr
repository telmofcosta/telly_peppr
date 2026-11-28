require "spec"
require "../../src/config/settings"

describe Config::Settings do
  it "shows Spec256 colour by default" do
    Config::Settings.from_json("{}").spec256_colour?.should be_true
  end

  it "round-trips the Spec256 colour toggle through JSON" do
    settings = Config::Settings.from_json("{}")
    settings.spec256_colour = false

    Config::Settings.from_json(settings.to_json).spec256_colour?.should be_false
  end
end
