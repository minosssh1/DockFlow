/**
 * Responsive, zero-idle-cost smooth scroll controller tuned for macOS trackpads & mouse wheels.
 * - Fixes async `scroll` event race so programmatic frames never reset `targetY`.
 * - Preserves full responsive travel on MacBook trackpads while gently smoothing discrete mouse wheels.
 * - Sleeps its requestAnimationFrame loop immediately once settled (0% idle CPU).
 */

export function initSmoothScroll(): () => void {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (reduced) {
    return () => {};
  }

  let targetY = window.scrollY;
  let currentY = window.scrollY;
  let lastAppliedY = window.scrollY;
  let lastProgrammaticAt = 0;
  let rafId: number | null = null;
  let lastTime = 0;
  let dampSpeed = 9.5;

  const getMaxScroll = () =>
    Math.max(0, document.documentElement.scrollHeight - window.innerHeight);

  const clampTarget = (y: number) => Math.max(0, Math.min(getMaxScroll(), y));

  const tick = (now: number) => {
    rafId = null;
    const dt = Math.min(0.05, Math.max(0.001, (now - lastTime) / 1000));
    lastTime = now;

    const diff = targetY - currentY;
    if (Math.abs(diff) < 0.5) {
      currentY = targetY;
      lastAppliedY = Math.round(currentY);
      lastProgrammaticAt = performance.now();
      window.scrollTo(0, lastAppliedY);
      return;
    }

    const factor = 1 - Math.exp(-dampSpeed * dt);
    currentY += diff * factor;

    lastAppliedY = Math.round(currentY);
    lastProgrammaticAt = performance.now();
    window.scrollTo(0, lastAppliedY);

    rafId = requestAnimationFrame(tick);
  };

  const startLoop = () => {
    if (rafId === null) {
      lastTime = performance.now();
      rafId = requestAnimationFrame(tick);
    }
  };

  const onWheel = (e: WheelEvent) => {
    // Allow native pinch-zoom
    if (e.ctrlKey || e.metaKey) return;

    let delta = e.deltaY;
    if (e.deltaMode === 1) delta *= 36;
    else if (e.deltaMode === 2) delta *= window.innerHeight * 0.85;

    // Detect trackpad (small/continuous deltas) vs notched mouse wheel (large discrete jumps)
    const isTrackpad = e.deltaMode === 0 && Math.abs(delta) < 48;

    e.preventDefault();

    if (rafId === null) {
      currentY = window.scrollY;
      targetY = currentY;
    }

    if (isTrackpad) {
      // Full natural trackpad travel with calm, silky smoothing
      dampSpeed = 10.5;
      targetY = clampTarget(targetY + delta * 1.15);
    } else {
      // Smoothly cap discrete mouse-wheel notches so fast spins never jump abruptly
      dampSpeed = 7.2;
      const capped = Math.max(-150, Math.min(150, delta));
      targetY = clampTarget(targetY + capped);
    }

    startLoop();
  };

  // Sync only when scroll came from outside our RAF loop (scrollbar drag, keyboard Home/End/PageDown)
  const onNativeScroll = () => {
    const now = performance.now();
    if (now - lastProgrammaticAt < 120 && Math.abs(window.scrollY - lastAppliedY) <= 2) {
      return;
    }
    if (rafId !== null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
    currentY = window.scrollY;
    targetY = currentY;
    lastAppliedY = currentY;
  };

  // Smooth glide for in-page anchor links
  const onAnchorClick = (e: MouseEvent) => {
    const target = e.target instanceof HTMLElement ? e.target.closest('a[href^="#"]') : null;
    if (!target) return;
    const href = target.getAttribute('href');
    if (!href || href === '#') return;
    const dest = document.querySelector<HTMLElement>(href);
    if (!dest) return;

    e.preventDefault();
    currentY = window.scrollY;
    const offsetTop = dest.getBoundingClientRect().top + window.scrollY - 76;
    dampSpeed = 6.2;
    targetY = clampTarget(offsetTop);
    startLoop();
  };

  const onResize = () => {
    targetY = clampTarget(targetY);
    currentY = clampTarget(currentY);
  };

  window.addEventListener('wheel', onWheel, { passive: false });
  window.addEventListener('scroll', onNativeScroll, { passive: true });
  window.addEventListener('click', onAnchorClick);
  window.addEventListener('resize', onResize, { passive: true });

  return () => {
    if (rafId !== null) cancelAnimationFrame(rafId);
    window.removeEventListener('wheel', onWheel);
    window.removeEventListener('scroll', onNativeScroll);
    window.removeEventListener('click', onAnchorClick);
    window.removeEventListener('resize', onResize);
  };
}
