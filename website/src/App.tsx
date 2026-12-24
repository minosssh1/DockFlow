import { useEffect } from 'react';
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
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

gsap.registerPlugin(ScrollTrigger);

export function App() {
  useEffect(() => {
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    // Uncapped native display refresh rate for GSAP (120 / 144 / 165 / 240+ Hz)
    gsap.ticker.lagSmoothing(500, 33);

    const sections = Array.from(
      document.querySelectorAll<HTMLElement>('section[data-section-index]')
    );

    const computeScrollSection = () => {
      if (sections.length === 0) return;
      const scrollY = window.scrollY;
      const vh = Math.max(1, window.innerHeight);
      const maxScroll = Math.max(1, document.documentElement.scrollHeight - vh);
      const anchorY = scrollY + vh * 0.45;

      // Purely continuous monotonic mapping across all 6 sections (zero jumps at boundaries or bottom)
      const anchors = sections.map((sec, idx) => {
        if (idx === 0) return vh * 0.45;
        if (idx === sections.length - 1) return maxScroll + vh * 0.45;
        return sec.offsetTop + Math.min(sec.offsetHeight * 0.28, vh * 0.36);
      });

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

      // Section 2 (Genie): smoothly scrubs Genie funnel 0% -> 100% across sticky or mobile travel
      let genieProgress = stageBridge.state.genieScrollProgress;
      const genieEl = sections[1];
      if (genieEl) {
        const rect = genieEl.getBoundingClientRect();
        const stickyTravel = Math.max(vh * 0.45, genieEl.offsetHeight - vh);
        const raw = -rect.top / stickyTravel;
        genieProgress = Math.max(0, Math.min(1, raw));
      }

      stageBridge.update({
        scrollSection: Math.max(0, Math.min(sections.length - 1, continuous)),
        genieScrollProgress: genieProgress,
      });
    };

    const destroySmoothScroll = initSmoothScroll(() => {
      computeScrollSection();
    });
    computeScrollSection();
    const onNativeScrollSync = () => {
      computeScrollSection();
    };
    window.addEventListener('scroll', onNativeScrollSync, { passive: true });
    window.addEventListener('resize', computeScrollSection, { passive: true });

    const ctx = gsap.context(() => {
      if (reduced) return;

      gsap.from('.hero-copy > *', {
        y: 16,
        opacity: 0,
        duration: 1.08,
        stagger: 0.09,
        ease: 'power3.out',
        clearProps: 'transform,opacity',
      });

      const blocks = gsap.utils.toArray<HTMLElement>('.reveal-block');
      blocks.forEach((el) => {
        gsap.from(el, {
          y: 22,
          opacity: 0,
          duration: 1.1,
          ease: 'power3.out',
          clearProps: 'transform,opacity',
          scrollTrigger: {
            trigger: el,
            start: 'top 85%',
            once: true,
          },
        });
      });
    });

    return () => {
      destroySmoothScroll();
      window.removeEventListener('scroll', onNativeScrollSync);
      window.removeEventListener('resize', computeScrollSection);
      ctx.revert();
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
