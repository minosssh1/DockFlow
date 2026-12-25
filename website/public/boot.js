(function () {
  var root = document.documentElement;
  var saved = null;
  try {
    var raw = localStorage.getItem('dockflow-theme');
    saved = raw === 'dark' || raw === 'light' ? raw : null;
  } catch (e) {}
  var isDark =
    saved === 'dark' ||
    (saved === null && window.matchMedia('(prefers-color-scheme: dark)').matches);
  root.dataset.theme = isDark ? 'dark' : 'light';

  var ua = navigator.userAgent || '';
  var mem = navigator.deviceMemory;
  var cores = navigator.hardwareConcurrency || 4;
  var conn = navigator.connection;
  var saveData = !!(
    conn &&
    (conn.saveData || conn.effectiveType === '2g' || conn.effectiveType === 'slow-2g')
  );
  var reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var reducedTrans = window.matchMedia('(prefers-reduced-transparency: reduce)').matches;
  var isWinOrLinux = /Windows|Linux/i.test(ua) && !/Android/i.test(ua);
  var isLowSpec = (typeof mem === 'number' && mem <= 2) || cores <= 2 || saveData;
  var isMidOrLite =
    isLowSpec ||
    (typeof mem === 'number' && mem <= 4) ||
    cores <= 4 ||
    reducedMotion ||
    reducedTrans ||
    isWinOrLinux;

  if (isMidOrLite) root.classList.add('perf-lite');
  if (isLowSpec) root.classList.add('perf-low');
})();
