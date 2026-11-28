# Does the work for requests on a thread of its own, one at a time, so the window never waits for it.
#
# Only the newest request counts. A request that arrives while another one is being worked on replaces any
# request still waiting, so a burst of requests costs one piece of work and not one for each. The work in
# progress is asked to stop: it is given a function to call as it goes, with how far it is, and the function
# returns false once a newer request has replaced it. Work that does not call it runs to its end, and its
# result is dropped.
#
# The window asks with `take` once a frame, and reads `progress`. Everything is behind a spin lock or an
# atomic, which never parks the fiber that asks: the window loop must stay on the thread that owns the
# OpenGL context.
class TunesGui::LatestWorker(Req, Res)
  IDLE = 5.milliseconds

  @lock = TunesGui::SpinLock.new
  @pending : {Req, Int64}? = nil
  @done : {Req, Res}? = nil
  @newest = Atomic(Int64).new(0)
  # How far the work in progress says it is, in thousandths.
  @progress = Atomic(Int32).new(0)
  @busy = false
  @running = true

  # *work* is given the request and the function to call as it goes; it must give a result for every
  # request. An error it raises is printed and the result dropped.
  def initialize(@name : String, &@work : Req, Proc(Float64, Bool) -> Res)
  end

  def start : Nil
    Fiber::ExecutionContext::Isolated.new(@name) { run }
  end

  # The thread ends after the work it is on; nothing waits for that.
  def stop : Nil
    @lock.synchronize { @running = false }
  end

  def submit(request : Req) : Nil
    serial = @newest.add(1) + 1
    @lock.synchronize { @pending = {request, serial} }
  end

  # The result of the newest request, once, when it is ready.
  def take : {Req, Res}?
    @lock.synchronize do
      done = @done
      @done = nil
      done
    end
  end

  # Whether a request is waiting or being worked on.
  def busy? : Bool
    @lock.synchronize { @busy || !@pending.nil? }
  end

  # How far the work in progress is, from 0.0 to 1.0, as the work reports it.
  def progress : Float64
    @progress.get / 1000.0
  end

  private def run : Nil
    while @lock.synchronize { @running }
      if job = next_job
        work(*job)
      else
        sleep IDLE
      end
    end
  end

  private def next_job : {Req, Int64}?
    @lock.synchronize do
      job = @pending
      @pending = nil
      @busy = !job.nil?
      job
    end
  end

  private def work(request : Req, serial : Int64) : Nil
    @progress.set(0)
    watch = ->(fraction : Float64) do
      @progress.set((fraction.clamp(0.0, 1.0) * 1000).to_i)
      serial == @newest.get
    end
    result = @work.call(request, watch)
    @lock.synchronize { @done = {request, result} if serial == @newest.get }
  rescue ex
    STDERR.puts "Telly Tunes: #{@name} failed:"
    STDERR.puts ex.inspect_with_backtrace
  ensure
    @lock.synchronize { @busy = false }
  end
end
