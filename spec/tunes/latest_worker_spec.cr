require "spec"
require "../../src/tunes_gui/spin_lock"
require "../../src/tunes_gui/latest_worker"

# Waits up to *seconds* for the block to be true.
private def wait_until(seconds : Float64 = 3.0, &)
  limit = Time.instant + seconds.seconds
  until yield
    return false if Time.instant > limit
    sleep 2.milliseconds
  end
  true
end

describe TunesGui::LatestWorker do
  it "gives the result of a request, with the request" do
    worker = TunesGui::LatestWorker(Int32, Int32).new("test") { |number, _watch| number * 2 }
    worker.start
    worker.submit(21)
    done = nil
    wait_until { done = worker.take }.should be_true
    done.should eq({21, 42})
    worker.take.should be_nil # once
    worker.stop
  end

  it "keeps only the newest request: the ones waiting are dropped, and so is a result that has been replaced" do
    started = [] of Int32
    release = Atomic(Bool).new(false)
    worker = TunesGui::LatestWorker(Int32, Int32).new("test") do |number, _watch|
      started << number
      if number == 1
        while !release.get(:sequentially_consistent)
          sleep 1.millisecond
        end
      end
      number
    end
    worker.start
    worker.submit(1)
    wait_until { started.includes?(1) }.should be_true # 1 is being worked on
    worker.submit(2)
    worker.submit(3)
    release.set(true, :sequentially_consistent)
    done = nil
    wait_until { done = worker.take }.should be_true
    done.should eq({3, 3})    # not 1: it was replaced while it ran
    started.should eq([1, 3]) # and 2 was never started
    wait_until { !worker.busy? }.should be_true
    worker.take.should be_nil
    worker.stop
  end

  it "is busy from the request until its work ends" do
    release = Atomic(Bool).new(false)
    worker = TunesGui::LatestWorker(Int32, Int32).new("test") do |number, _watch|
      while !release.get(:sequentially_consistent)
        sleep 1.millisecond
      end
      number
    end
    worker.start
    worker.busy?.should be_false
    worker.submit(1)
    worker.busy?.should be_true
    release.set(true, :sequentially_consistent)
    wait_until { !worker.busy? }.should be_true
    worker.stop
  end

  it "tells the work when a newer request has replaced it, and shows how far the work says it is" do
    stopped_after = Atomic(Int32).new(-1)
    worker = TunesGui::LatestWorker(Int32, Int32).new("test") do |number, watch|
      if number == 1
        steps = 0
        loop do
          break unless watch.call(steps / 1000.0)
          steps += 1
          sleep 1.millisecond
        end
        stopped_after.set(steps)
      end
      number
    end
    worker.start
    worker.submit(1)
    wait_until { worker.progress > 0.0 }.should be_true # it reports as it goes
    worker.progress.should be < 1.0
    worker.submit(2) # replaces it: the next call of watch says stop
    done = nil
    wait_until { done = worker.take }.should be_true
    done.should eq({2, 2})
    stopped_after.get.should be > 0
    worker.stop
  end

  it "survives an error in the work, dropping that result" do
    worker = TunesGui::LatestWorker(Int32, Int32).new("test") do |number, _watch|
      raise "boom" if number == 1
      number
    end
    worker.start
    worker.submit(1)
    wait_until { !worker.busy? }.should be_true
    worker.take.should be_nil
    worker.submit(2)
    done = nil
    wait_until { done = worker.take }.should be_true
    done.should eq({2, 2})
    worker.stop
  end
end
