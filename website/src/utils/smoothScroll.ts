/**
 * High-refresh-rate (60 / 120 / 144 / 165 / 240+ Hz) sub-pixel smooth scroll controller.
 * - Sub-pixel floating-point updates prevent stair-stepping at 144–240Hz.
 * - Preserves full responsive travel on MacBook trackpads while gently smoothing notched mouse wheels.
 * - Invokes optional per-frame `onScrollFrame` callback inside the exact same RAF tick for zero-lag 3D sync.
 * - Sleeps RAF immediately once settled (0% idle CPU).
 */

export function initSmoothScroll(onScrollFrame?: () => void): () => void {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const ua = navigator.userAgent || '';
  const platform = navigator.platform || '';
  const isAppleDesktop = /Mac/i.test(platform) && !/iPhone|iPad|iPod/i.test(ua);

  // On Windows & Linux (AMD / NVIDIA / Intel), let the browser's hardware compositor thread
  // drive wheel scrolling natively (passive, zero main-thread blocking, zero scroll stutter!).
  // Keep smooth anchor jumps everywhere and silky trackpad/wheel smoothing on macOS.
  if (reduced || !isAppleDesktop) {
    const onAnchorOnly = (e: MouseEvent) => {
      const target = e.target instanceof HTMLElement ? e.target.closest('a[href^="#"]') : null;
      if (!target) return;
      const href = target.getAttribute('href');
      if (!href || href === '#') return;
      const dest = document.querySelector<HTMLElement>(href);
      if (!dest) return;
      e.preventDefault();
      const top = Math.max(0, dest.getBoundingClientRect().top + window.scrollY - 76);
      window.scrollTo({ top, behavior: reduced ? 'auto' : 'smooth' });
    };
    window.addEventListener('click', onAnchorOnly);
    return () => {
      window.removeEventListener('click', onAnchorOnly);
    };
  }

  let targetY = window.scrollY;
  let currentY = window.scrollY;
  let lastAppliedY = window.scrollY;
  let lastProgrammaticAt = 0;
  let rafId: number | null = null;
  let lastTime = 0;
  let dampSpeed = 10.0;

  const getMaxScroll = () =>
    Math.max(0, document.documentElement.scrollHeight - window.innerHeight);

  const clampTarget = (y: number) => Math.max(0, Math.min(getMaxScroll(), y));

  const applyScroll = (y: number) => {
    lastAppliedY = y;
    lastProgrammaticAt = performance.now();
    window.scrollTo(0, y);
    onScrollFrame?.();
  };

  const tick = (now: number) => {
    rafId = null;
    // Sub-millisecond floor (0.5ms) cleanly supports 144Hz, 165Hz, 240Hz, and 360Hz displays
    const dt = Math.min(0.05, Math.max(0.0005, (now - lastTime) / 1000));
    lastTime = now;

    const diff = targetY - currentY;
    if (Math.abs(diff) < 0.2) {
      currentY = targetY;
      applyScroll(Math.round(currentY));
      return;
    }

    const factor = 1 - Math.exp(-dampSpeed * dt);
    currentY += diff * factor;
    applyScroll(currentY);

    rafId = requestAnimationFrame(tick);
  };

  const startLoop = () => {
    if (rafId === null) {
      lastTime = performance.now();
      rafId = requestAnimationFrame(tick);
    }
  };

  const onWheel = (e: WheelEvent) => {
    if (e.ctrlKey || e.metaKey) return;

    let delta = e.deltaY;
    if (e.deltaMode === 1) delta *= 36;
    else if (e.deltaMode === 2) delta *= window.innerHeight * 0.85;

    const isTrackpad = e.deltaMode === 0 && Math.abs(delta) < 48;
    e.preventDefault();

    if (rafId === null) {
      currentY = window.scrollY;
      targetY = currentY;
    }

    if (isTrackpad) {
      dampSpeed = 11.2;
      targetY = clampTarget(targetY + delta * 1.15);
    } else {
      dampSpeed = 7.4;
      const capped = Math.max(-155, Math.min(155, delta));
      targetY = clampTarget(targetY + capped);
    }

    startLoop();
  };

  const onNativeScroll = () => {
    const now = performance.now();
    if (now - lastProgrammaticAt < 120 && Math.abs(window.scrollY - lastAppliedY) <= 2.5) {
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
    dampSpeed = 6.4;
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
