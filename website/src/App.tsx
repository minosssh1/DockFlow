import { useEffect } from 'react';
import { TopNav } from './components/TopNav';
import { SceneCanvas } from './scene/SceneCanvas';
import { stageBridge } from './scene/stageBridge';
import { initSmoothScroll } from './utils/smoothScroll';
import { HeroSection } from './sections/HeroSection';
import { GenieSection } from './sections/GenieSection';
import { SmartCloseSection } from './sections/SmartCloseSection';
import { InterfaceSection } from './sections/InterfaceSection';
import { FeaturesSection } from './sections/FeaturesSection';
import { DownloadSection } from './sections/DownloadSection';

export function App() {
  useEffect(() => {
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    const sections = Array.from(
      document.querySelectorAll<HTMLElement>('section[data-section-index]')
    );

    // Cached layout metrics (refreshed only on resize / fonts / body height changes -> 0 layout reads on scroll!)
    let vh = Math.max(1, window.innerHeight);
    let anchors: number[] = new Array(sections.length).fill(0);
    let genieDocTop = 0;
    let genieStickyTravel = vh;
    let lastScrollY = -1;

    const measureSectionLayout = () => {
      if (sections.length === 0) return;
      vh = Math.max(1, window.innerHeight);
      const maxScroll = Math.max(1, document.documentElement.scrollHeight - vh);
      for (let i = 0; i < sections.length; i++) {
        if (i === 0) {
          anchors[i] = vh * 0.45;
        } else if (i === sections.length - 1) {
          anchors[i] = maxScroll + vh * 0.45;
        } else {
          anchors[i] =
            sections[i].offsetTop + Math.min(sections[i].offsetHeight * 0.28, vh * 0.36);
        }
      }
      const genieEl = sections[1];
      if (genieEl) {
        genieDocTop = genieEl.offsetTop;
        genieStickyTravel = Math.max(vh * 0.45, genieEl.offsetHeight - vh);
      }
      lastScrollY = -1;
    };

    const computeScrollSection = () => {
      if (sections.length === 0) return;
      const scrollY = window.scrollY;
      if (scrollY === lastScrollY) return;
      lastScrollY = scrollY;

      const anchorY = scrollY + vh * 0.45;
      let continuous = 0;

      if (anchorY <= anchors[0]) {
        continuous = 0;
      } else if (anchorY >= anchors[anchors.length - 1]) {
        continuous = sections.length - 1;
      } else {
        for (let i = 0; i < anchors.length - 1; i++) {
          if (anchorY >= anchors[i] && anchorY <= anchors[i + 1]) {
            const span = Math.max(1, anchors[i + 1] - anchors[i]);
            continuous = i + (anchorY - anchors[i]) / span;
            break;
          }
        }
      }

      const genieTop = genieDocTop - scrollY;
      const genieProgress = Math.max(0, Math.min(1, -genieTop / genieStickyTravel));
      stageBridge.setScroll(
        Math.max(0, Math.min(sections.length - 1, continuous)),
        genieProgress
      );
    };

    measureSectionLayout();
    computeScrollSection();

    let scrollRaf = 0;
    const onNativeScroll = () => {
      if (scrollRaf) return;
      scrollRaf = requestAnimationFrame(() => {
        scrollRaf = 0;
        computeScrollSection();
      });
    };

    let measureRaf = 0;
    const scheduleMeasure = () => {
      if (measureRaf) return;
      measureRaf = requestAnimationFrame(() => {
        measureRaf = 0;
        measureSectionLayout();
        computeScrollSection();
      });
    };

    const destroySmoothScroll = initSmoothScroll(computeScrollSection);
    window.addEventListener('scroll', onNativeScroll, { passive: true });
    window.addEventListener('resize', scheduleMeasure, { passive: true });
    document.fonts?.ready.then(scheduleMeasure);

    let ro: ResizeObserver | null = null;
    if (typeof ResizeObserver !== 'undefined' && document.body) {
      ro = new ResizeObserver(scheduleMeasure);
      ro.observe(document.body);
    }

    // Native zero-dependency IntersectionObserver reveal (replaces 115 KB GSAP + ScrollTrigger)
    const revealEls = Array.from(document.querySelectorAll<HTMLElement>('.reveal-block'));
    let io: IntersectionObserver | null = null;
    if (reduced || typeof IntersectionObserver === 'undefined') {
      for (const el of revealEls) el.classList.add('is-revealed');
    } else {
      io = new IntersectionObserver(
        (entries) => {
          for (const entry of entries) {
            if (entry.isIntersecting) {
              entry.target.classList.add('is-revealed');
              io?.unobserve(entry.target);
            }
          }
        },
        { rootMargin: '0px 0px -12% 0px', threshold: 0.02 }
      );
      for (const el of revealEls) io.observe(el);
    }

    return () => {
      destroySmoothScroll();
      if (scrollRaf) cancelAnimationFrame(scrollRaf);
      if (measureRaf) cancelAnimationFrame(measureRaf);
      window.removeEventListener('scroll', onNativeScroll);
      window.removeEventListener('resize', scheduleMeasure);
      ro?.disconnect();
      io?.disconnect();
    };
  }, []);

  return (
    <div className="app-shell">
      <SceneCanvas />
      <TopNav />
      <main className="page-main">
        <HeroSection />
        <GenieSection />
        <SmartCloseSection />
        <InterfaceSection />
        <FeaturesSection />
        <DownloadSection />
      </main>
    </div>
  );
}

export default App;
