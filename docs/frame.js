// Plays a tape load in the window frame as the page scrolls (see style.css).
// The scroll position picks the part of the load: nothing for the first 2%
// of the page, then the pilot tone up to 35%, the data up to 95%, then
// nothing again. While the page scrolls, the stripes jump to a random
// scanline up to 50 times a second, as the border does on a real Spectrum,
// where the tape and the TV frames are not in step. When the system asks for
// reduced motion the stripes do not jump.
(function () {
  var root = document.documentElement;
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  var FRAME_MS = 20; // one Spectrum frame at 50 Hz
  var SCANLINE_PX = 2; // as drawn by style.css
  var DATA_LINES = 726; // the taller of the two stripe images
  var lastJump = 0;
  var queued = false;

  function phase() {
    var max = root.scrollHeight - root.clientHeight;
    var progress = max > 0 ? window.scrollY / max : 0;
    if (progress < 0.02) return "waiting";
    if (progress < 0.35) return "pilot";
    if (progress < 0.95) return "data";
    return "done";
  }

  function update(now) {
    queued = false;
    root.dataset.tape = phase();
    if (reduceMotion.matches || now - lastJump < FRAME_MS) return;
    lastJump = now;
    var line = Math.floor(Math.random() * DATA_LINES);
    root.style.setProperty("--frame-y", line * SCANLINE_PX + "px");
  }

  window.addEventListener("scroll", function () {
    if (!queued) {
      queued = true;
      window.requestAnimationFrame(update);
    }
  }, { passive: true });

  root.dataset.tape = phase();
})();
