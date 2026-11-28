# A lock that waits by spinning, and never parks the fiber that asks for it.
#
# The window loop has to stay on the thread that owns the OpenGL context. A lock that parks a
# waiting fiber (`Sync::Mutex`) can let it resume on another thread, and the next GL call then
# crashes. The sections it guards are short, so spinning costs little. It is not reentrant.
class TunesGui::SpinLock
  @held = Atomic(Bool).new(false)

  def synchronize(& : -> T) : T forall T
    acquire
    begin
      yield
    ensure
      @held.set(false, :sequentially_consistent)
    end
  end

  private def acquire : Nil
    until @held.swap(true, :sequentially_consistent) == false
      Thread.yield
    end
  end
end
