/**
 * Cross-platform adaptive scroll controller:
 * - On Windows, Linux (AMD / NVIDIA / Intel), mobile, low-CPU (<= 4 cores), low-RAM (<= 4GB),
 *   or reduced-motion devices: preserves 100% native off-main-thread hardware compositor scrolling
 *   with smooth anchor navigation (zero wheel hijacking, zero main-thread scroll stutter).
 * - On Apple Silicon / multi-core macOS desktops: applies silky sub-pixel inertial damping for
 *   notched mouse wheels and smooth trackpad scrolling without per-event layout reads.
 */

function resolveAnchorTarget(href: string | null): HTMLElement | null {
  if (!href || href === '#' || !href.startsWith('#')) return null;
  let id: string;
  try {
    id = decodeURIComponent(href.slice(1));
  } catch {
    return null;
  }
  if (!id) return null;
  return document.getElementById(id);
}

export function initSmoothScroll(onScrollFrame?: () => void): () => void {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const ua = navigator.userAgent || '';
  const platform = navigator.platform || '';
  const isAppleDesktop = /Mac/i.test(platform) && !/iPhone|iPad|iPod/i.test(ua);
  const cores = navigator.hardwareConcurrency || 4;
  const mem = (navigator as Navigator & { deviceMemory?: number }).deviceMemory;
  const isLowSpec = cores <= 4 || (typeof mem === 'number' && mem <= 4);

  if (reduced || !isAppleDesktop || isLowSpec) {
    const onAnchorOnly = (e: MouseEvent) => {
      const target = e.target instanceof Element ? e.target.closest('a[href^="#"]') : null;
      if (!target) return;
      const dest = resolveAnchorTarget(target.getAttribute('href'));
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
  let cachedMaxScroll = Math.max(
    0,
    document.documentElement.scrollHeight - window.innerHeight
  );

  const refreshMaxScroll = () => {
    cachedMaxScroll = Math.max(
      0,
      document.documentElement.scrollHeight - window.innerHeight
    );
  };

  const clampTarget = (y: number) => Math.max(0, Math.min(cachedMaxScroll, y));

  const applyScroll = (y: number) => {
    lastAppliedY = y;
    lastProgrammaticAt = performance.now();
    window.scrollTo(0, y);
    onScrollFrame?.();
  };

  const tick = (now: number) => {
    rafId = null;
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

    // Distinguish MacBook trackpad (pixel-mode, often fractional or non-120-multiple) from notched mice
    const isNotchedMouse =
      e.deltaMode !== 0 || (Math.abs(delta) >= 60 && Math.abs(delta % 40) < 0.5 && e.deltaX === 0);

    e.preventDefault();

    if (rafId === null) {
      refreshMaxScroll();
      currentY = window.scrollY;
      targetY = currentY;
    }

    if (!isNotchedMouse) {
      dampSpeed = 12.0;
      targetY = clampTarget(targetY + delta * 1.15);
    } else {
      dampSpeed = 7.8;
      const capped = Math.max(-180, Math.min(180, delta));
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
    const target = e.target instanceof Element ? e.target.closest('a[href^="#"]') : null;
    if (!target) return;
    const dest = resolveAnchorTarget(target.getAttribute('href'));
    if (!dest) return;

    e.preventDefault();
    refreshMaxScroll();
    currentY = window.scrollY;
    const offsetTop = dest.getBoundingClientRect().top + window.scrollY - 76;
    dampSpeed = 6.6;
    targetY = clampTarget(offsetTop);
    startLoop();
  };

  let resizeRaf = 0;
  const onResize = () => {
    if (resizeRaf) return;
    resizeRaf = requestAnimationFrame(() => {
      resizeRaf = 0;
      refreshMaxScroll();
      targetY = clampTarget(targetY);
      currentY = clampTarget(currentY);
    });
  };

  let ro: ResizeObserver | null = null;
  if (typeof ResizeObserver !== 'undefined' && document.body) {
    ro = new ResizeObserver(onResize);
    ro.observe(document.body);
  }

  window.addEventListener('wheel', onWheel, { passive: false });
  window.addEventListener('scroll', onNativeScroll, { passive: true });
  window.addEventListener('click', onAnchorClick);
  window.addEventListener('resize', onResize, { passive: true });

  return () => {
    if (rafId !== null) cancelAnimationFrame(rafId);
    if (resizeRaf) cancelAnimationFrame(resizeRaf);
    ro?.disconnect();
    window.removeEventListener('wheel', onWheel);
    window.removeEventListener('scroll', onNativeScroll);
    window.removeEventListener('click', onAnchorClick);
    window.removeEventListener('resize', onResize);
  };
}
