# Makes sure the window's OpenGL context is the one OpenGL calls go to on this thread, and says on stderr when
# it was not.
#
# The context is current for one thread. GLFW keeps its own record of which context is current and the system
# keeps another; a plain GL call goes by the system's, and a call with none current crashes inside the driver.
# So the context is made current again before the GL calls of every frame, and a frame that finds it missing, or
# finds itself on another thread, reports it. Which of the two it is tells where to look.
{% if flag?(:darwin) %}
  @[Link(framework: "OpenGL")]
  lib LibCGL
    fun current_context = CGLGetCurrentContext : Void*
  end
{% end %}

module TunesGui::GLContext
  # Returns false, and leaves the context alone, when this is not the thread that owns it: GLFW and the window
  # system refuse to use it from another one, and the caller should draw nothing. *where* names the place in
  # the frame; *window_thread* is the thread that made the context current first.
  def self.make_current(window : Void*, where : String, window_thread : Thread) : Bool
    unless Thread.current.same?(window_thread)
      STDERR.puts "Telly Tunes: #{where}: running on another thread than the one that owns the OpenGL context"
      return false
    end
    {% if flag?(:darwin) %}
      if LibCGL.current_context.null?
        STDERR.puts "Telly Tunes: #{where}: no OpenGL context was current; making it current again"
      end
    {% end %}
    LibGLFW.make_context_current(window)
    true
  end
end
