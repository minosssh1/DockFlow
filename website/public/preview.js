(function () {
  var BASE_W = 1512;
  var BASE_H = 945;
  var MIN_PAD = 36;
  var shell = document.getElementById('preview-shell');
  var frame = document.getElementById('preview-frame');
  if (!shell || !frame) return;
  var rafId = 0;

  function fit() {
    rafId = 0;
    var availW = Math.max(320, window.innerWidth - MIN_PAD * 2);
    var availH = Math.max(240, window.innerHeight - MIN_PAD * 2);
    var scale = Math.min(availW / BASE_W, availH / BASE_H, 1);
    shell.style.width = Math.round(BASE_W * scale) + 'px';
    shell.style.height = Math.round(BASE_H * scale) + 'px';
    frame.style.transform = 'scale(' + scale + ')';
  }

  fit();
  window.addEventListener(
    'resize',
    function () {
      if (!rafId) rafId = requestAnimationFrame(fit);
    },
    { passive: true }
  );
})();
