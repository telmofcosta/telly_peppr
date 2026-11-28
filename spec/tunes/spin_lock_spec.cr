require "spec"
require "../../src/tunes_gui/spin_lock"

describe TunesGui::SpinLock do
  it "returns what the block returns" do
    TunesGui::SpinLock.new.synchronize { 42 }.should eq(42)
  end

  it "lets one thread at a time into the block" do
    lock = TunesGui::SpinLock.new
    counter = 0
    threads = 4
    per_thread = 20_000
    finished = Channel(Nil).new
    threads.times do |i|
      Fiber::ExecutionContext::Isolated.new("spin#{i}") do
        per_thread.times { lock.synchronize { counter += 1 } }
        finished.send(nil)
      end
    end
    threads.times { finished.receive }
    counter.should eq(threads * per_thread)
  end

  it "is released when the block raises" do
    lock = TunesGui::SpinLock.new
    expect_raises(Exception, "boom") { lock.synchronize { raise "boom" } }
    lock.synchronize { :free }.should eq(:free)
  end

  it "keeps the fiber that waits on the thread it was on" do
    lock = TunesGui::SpinLock.new
    holder_started = Channel(Nil).new
    release = Atomic(Bool).new(false)
    Fiber::ExecutionContext::Isolated.new("holder") do
      lock.synchronize do
        holder_started.send(nil)
        while !release.get(:sequentially_consistent)
          Thread.yield
        end
      end
    end
    holder_started.receive
    before = Thread.current
    Fiber::ExecutionContext::Isolated.new("releaser") do
      sleep 20.milliseconds
      release.set(true, :sequentially_consistent)
    end
    lock.synchronize { }
    Thread.current.same?(before).should be_true
  end
end
