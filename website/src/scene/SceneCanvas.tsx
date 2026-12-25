import { useEffect, useRef, useState } from 'react';
import { stageBridge } from './stageBridge';
import { assetUrl } from '../utils/assetUrl';

type NavConnection = { saveData?: boolean; effectiveType?: string };

export function SceneCanvas() {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const tooltipRef = useRef<HTMLDivElement | null>(null);
  const tooltipNameRef = useRef<HTMLSpanElement | null>(null);
  const tooltipHintRef = useRef<HTMLSpanElement | null>(null);
  const [heroReady, setHeroReady] = useState(false);
  const [contextLost, setContextLost] = useState(false);
  const [webglFailed, setWebglFailed] = useState(false);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    // Respect Save-Data / 2G low-bandwidth connections with lightweight static poster
    const conn = (navigator as Navigator & { connection?: NavConnection }).connection;
    if (conn?.saveData || conn?.effectiveType === '2g' || conn?.effectiveType === 'slow-2g') {
      document.documentElement.classList.add('no-webgl');
      setWebglFailed(true);
      return;
    }

    let stageInstance: { dispose: () => void } | null = null;
    let cancelled = false;
    let bootRafId = 0;

    // Defer dynamic 3D import by 1 animation frame so hero LCP & hydration finish uncontested
    bootRafId = requestAnimationFrame(() => {
      if (cancelled) return;
      import('./DockFlowStage')
        .then(({ DockFlowStage }) => {
          if (cancelled || !canvasRef.current) return;
          stageInstance = new DockFlowStage(canvasRef.current, {
            onHeroReady: () => {
              if (!cancelled) setHeroReady(true);
            },
            onContextLost: () => {
              if (!cancelled) setContextLost(true);
            },
            onContextRestored: () => {
              if (!cancelled) setContextLost(false);
            },
            onWebGLError: () => {
              if (!cancelled) {
                document.documentElement.classList.add('no-webgl');
                setWebglFailed(true);
              }
            },
          });
        })
        .catch(() => {
          if (!cancelled) {
            document.documentElement.classList.add('no-webgl');
            setWebglFailed(true);
          }
        });
    });

    // Imperative DOM ref tooltip update: 0 React re-renders while hovering/moving over 3D Dock icons
    let lastTooltipIdx = -1;
    const unsubTooltip = stageBridge.subscribeUIKey('hoveredDock', () => {
      const tip = stageBridge.state.hoveredDock;
      const el = tooltipRef.current;
      if (!el) return;
      if (!tip) {
        if (lastTooltipIdx !== -1) {
          el.style.opacity = '0';
          el.style.visibility = 'hidden';
          lastTooltipIdx = -1;
        }
        return;
      }
      if (tip.index !== lastTooltipIdx) {
        if (tooltipNameRef.current) tooltipNameRef.current.textContent = tip.name;
        if (tooltipHintRef.current) tooltipHintRef.current.textContent = tip.hint;
        el.style.visibility = 'visible';
        el.style.opacity = '1';
        lastTooltipIdx = tip.index;
      }
      el.style.transform = `translate3d(${Math.round(tip.screenX)}px, ${Math.round(tip.screenY)}px, 0)`;
    });

    return () => {
      cancelled = true;
      if (bootRafId) cancelAnimationFrame(bootRafId);
      unsubTooltip();
      stageInstance?.dispose();
    };
  }, []);

  const showPoster = !heroReady || webglFailed || contextLost;

  return (
    <>
      <div className="stage-backdrop" aria-hidden="true">
        <div className="stage-grid-bg" />

        <img
          src={assetUrl('assets/hero-poster.webp')}
          alt=""
          width={1600}
          height={1000}
          className={`stage-poster ${showPoster ? '' : 'is-hidden'}`}
          decoding="async"
        />

        {!webglFailed && (
          <canvas
            ref={canvasRef}
            className={`stage-canvas ${heroReady && !contextLost ? 'is-ready' : ''}`}
          />
        )}
      </div>

      <div
        ref={tooltipRef}
        className="dock-raycast-tooltip"
        style={{ opacity: 0, visibility: 'hidden' }}
        role="status"
        aria-live="polite"
      >
        <span ref={tooltipNameRef} className="dock-raycast-tooltip__name" />
        <span ref={tooltipHintRef} className="dock-raycast-tooltip__hint" />
      </div>
    </>
  );
}
