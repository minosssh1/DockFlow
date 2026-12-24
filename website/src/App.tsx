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
      const anchorY = scrollY + vh * 0.45;

      let continuous = 0;
      const atBottom =
        scrollY + vh >= document.documentElement.scrollHeight - 40;
      if (atBottom) {
        continuous = sections.length - 1;
      } else {
        for (let i = 0; i < sections.length - 1; i++) {
          const curStart = sections[i].offsetTop + Math.min(sections[i].offsetHeight * 0.3, vh * 0.4);
          const nextStart = sections[i + 1].offsetTop + Math.min(sections[i + 1].offsetHeight * 0.3, vh * 0.4);
          if (anchorY >= curStart && anchorY <= nextStart) {
            const span = Math.max(1, nextStart - curStart);
            continuous = i + (anchorY - curStart) / span;
            break;
          } else if (anchorY > nextStart) {
            continuous = i + 1;
          }
        }
      }

      // Section 2 (Genie) has a generous 220vh sticky runway:
      // scroll smoothly scrubs Genie funnel 0% -> 100% across the entire sticky distance!
      let genieProgress = stageBridge.state.genieScrollProgress;
      const genieEl = sections[1];
      if (genieEl) {
        const rect = genieEl.getBoundingClientRect();
        const stickyTravel = Math.max(1, genieEl.offsetHeight - vh);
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
      stageBridge.renderSync?.();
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
