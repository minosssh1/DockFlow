import { useEffect, useRef, useState } from 'react';
import { stageBridge, type DockHoverTooltip } from './stageBridge';
import { assetUrl } from '../utils/assetUrl';

export function SceneCanvas() {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const [heroReady, setHeroReady] = useState(false);
  const [webglFailed, setWebglFailed] = useState(false);
  const [tooltip, setTooltip] = useState<DockHoverTooltip | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    let stageInstance: { dispose: () => void } | null = null;
    let cancelled = false;

    import('./DockFlowStage')
      .then(({ DockFlowStage }) => {
        if (cancelled || !canvasRef.current) return;
        stageInstance = new DockFlowStage(canvasRef.current, {
          onHeroReady: () => {
            if (!cancelled) setHeroReady(true);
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

    const unsubUI = stageBridge.subscribeUI(() => {
      setTooltip(stageBridge.state.hoveredDock);
    });

    return () => {
      cancelled = true;
      unsubUI();
      stageInstance?.dispose();
    };
  }, []);

  return (
    <>
      <div className="stage-backdrop" aria-hidden="true">
        <div className="stage-grid-bg" />

        <img
          src={assetUrl('assets/hero-poster.webp')}
          alt=""
          className={`stage-poster ${heroReady && !webglFailed ? 'is-hidden' : ''}`}
          decoding="async"
        />

        {!webglFailed && (
          <canvas
            ref={canvasRef}
            className={`stage-canvas ${heroReady ? 'is-ready' : ''}`}
          />
        )}
      </div>

      {tooltip && (
        <div
          className="dock-raycast-tooltip"
          style={{
            transform: `translate3d(${Math.round(tooltip.screenX)}px, ${Math.round(tooltip.screenY)}px, 0)`,
          }}
          role="status"
          aria-live="polite"
        >
          <span className="dock-raycast-tooltip__name">{tooltip.name}</span>
          <span className="dock-raycast-tooltip__hint">{tooltip.hint}</span>
        </div>
      )}
    </>
  );
}
