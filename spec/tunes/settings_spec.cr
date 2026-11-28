require "spec"
require "file_utils"
require "../../src/tunes_gui/settings"

private def in_config_dir(&)
  root = File.join(Dir.tempdir, "tunes_settings_spec_#{Process.pid}_#{Random.rand(1_000_000)}")
  previous = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = root
  begin
    yield root
  ensure
    previous ? (ENV["XDG_CONFIG_HOME"] = previous) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(root)
  end
end

describe TunesGui::Settings do
  it "gives the defaults when there is no settings file" do
    in_config_dir do
      settings = TunesGui::Settings.load
      settings.files_open?.should be_true
      settings.details_open?.should be_true
      settings.dir.should be_nil
    end
  end

  it "keeps what was saved" do
    in_config_dir do |root|
      settings = TunesGui::Settings.new
      settings.files_open = false
      settings.details_open = false
      settings.dir = "/some/where"
      settings.last_monitor = "Display 300x200"
      settings.monitors["Display 300x200"] = TunesGui::WindowGeometry::Rect.new(10, 20, 900, 700)
      settings.save
      File.exists?(File.join(root, "telly-tunes", "settings.json")).should be_true
      loaded = TunesGui::Settings.load
      loaded.files_open?.should be_false
      loaded.details_open?.should be_false
      loaded.dir.should eq("/some/where")
      loaded.last_monitor.should eq("Display 300x200")
      loaded.monitors["Display 300x200"].should eq(TunesGui::WindowGeometry::Rect.new(10, 20, 900, 700))
    end
  end

  it "gives the defaults for a damaged file" do
    in_config_dir do
      Dir.mkdir_p(TunesGui::Settings.dir)
      File.write(TunesGui::Settings.path, "{not json")
      TunesGui::Settings.load.files_open?.should be_true
    end
  end

  it "keeps the layout file next to the settings" do
    in_config_dir do
      File.dirname(TunesGui::Settings.ini_path).should eq(TunesGui::Settings.dir)
    end
  end
end
