# Escript script runner integration: ticks the script after each emulated frame.

class Gui::App
  private def tick_script_runner(unless_paused : Bool) : Nil
    return if unless_paused
    runner = @script_runner
    return if runner.nil?
    status = runner.tick_due_events
    case status
    when Escript::Runner::Status::Stopped, Escript::Runner::Status::StoppedAtPc
      @panels.paused = true
      @script_runner = nil
    when Escript::Runner::Status::Done
      @script_runner = nil
    end
  end
end
