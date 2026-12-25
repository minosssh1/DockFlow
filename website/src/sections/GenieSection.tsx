import { useEffect, useRef, useState } from 'react';
import { RotateCcw, Minimize2, Maximize2 } from 'lucide-react';
import { stageBridge } from '../scene/stageBridge';

const PHASES = [
  { label: 'Окно', threshold: 0 },
  { label: 'Изгиб', threshold: 25 },
  { label: 'Воронка', threshold: 58 },
  { label: 'В иконке', threshold: 88 },
] as const;

function getPhaseIndex(pct: number): number {
  if (pct >= 88) return 3;
  if (pct >= 58) return 2;
  if (pct >= 25) return 1;
  return 0;
}

export function GenieSection() {
  const [manualState, setManualState] = useState<'scroll' | 'minimized' | 'expanded'>('scroll');
  const [phaseIdx, setPhaseIdx] = useState(0);
  const [isMinimizedState, setIsMinimizedState] = useState(false);

  const sliderRef = useRef<HTMLInputElement | null>(null);
  const pctLabelRef = useRef<HTMLSpanElement | null>(null);
  const replayTimerRef = useRef<number | null>(null);
  const lastPctRef = useRef(0);

  const syncDomSlider = (pct: number) => {
    lastPctRef.current = pct;
    if (sliderRef.current) sliderRef.current.value = String(pct);
    if (pctLabelRef.current) pctLabelRef.current.textContent = `${pct}%`;
    const nextPhase = getPhaseIndex(pct);
    setPhaseIdx((prev) => (prev !== nextPhase ? nextPhase : prev));
    const nextMin = pct > 55;
    setIsMinimizedState((prev) => (prev !== nextMin ? nextMin : prev));
  };

  useEffect(() => {
    // Imperative scroll progress sync: updates slider & % via DOM refs (only ~4 React commits across 0..100%)
    const unsubScroll = stageBridge.subscribeGenieScroll((progress) => {
      if (stageBridge.state.genieManualTarget === null) {
        const pct = Math.round(progress * 100);
        if (pct !== lastPctRef.current) {
          syncDomSlider(pct);
        }
      }
    });

    const unsubUI = stageBridge.subscribeUIKey('genie', () => {
      const m = stageBridge.state.genieManualTarget;
      if (m !== null) {
        const pct = Math.round(m * 100);
        setManualState(m > 0.5 ? 'minimized' : 'expanded');
        syncDomSlider(pct);
      } else {
        setManualState('scroll');
        syncDomSlider(Math.round(stageBridge.state.genieScrollProgress * 100));
      }
    });

    return () => {
      unsubScroll();
      unsubUI();
      if (replayTimerRef.current !== null) {
        window.clearTimeout(replayTimerRef.current);
      }
    };
  }, []);

  const handleToggleMinimize = () => {
    const currentlyMinimized =
      manualState === 'minimized' || (manualState === 'scroll' && lastPctRef.current > 55);
    const nextVal = currentlyMinimized ? 0 : 1;
    setManualState(currentlyMinimized ? 'expanded' : 'minimized');
    syncDomSlider(nextVal * 100);
    stageBridge.update({ genieManualTarget: nextVal }, 'genie');
    stageBridge.triggerIconBounce(2);
    stageBridge.triggerHapticPulse();
  };

  const handleReplay = () => {
    if (replayTimerRef.current !== null) {
      window.clearTimeout(replayTimerRef.current);
    }
    setManualState('expanded');
    syncDomSlider(0);
    stageBridge.update({ genieManualTarget: 0 }, 'genie');
    replayTimerRef.current = window.setTimeout(() => {
      replayTimerRef.current = null;
      setManualState('minimized');
      syncDomSlider(100);
      stageBridge.update({ genieManualTarget: 1 }, 'genie');
      stageBridge.triggerIconBounce(2);
      stageBridge.triggerHapticPulse();
    }, 420);
  };

  const handleScrub = (val: number) => {
    setManualState(val > 50 ? 'minimized' : 'expanded');
    syncDomSlider(val);
    stageBridge.update({ genieManualTarget: val / 100 });
  };

  const handleReturnToScroll = () => {
    setManualState('scroll');
    stageBridge.update({ genieManualTarget: null }, 'genie');
  };

  const isMinimized =
    manualState === 'minimized' || (manualState === 'scroll' && isMinimizedState);

  return (
    <section
      id="genie"
      className="section section--runway section--genie"
      data-section-index="1"
    >
      <div className="sticky-stage">
        <div className="container split-stage">
          <div className="stage-panel text-blur-zone reveal-block">
            <div className="section-kicker">
              <span className="section-kicker__num">02</span>
              <span>Эффект Джинна в Dock</span>
            </div>

            <h2 className="section-title">
              Повторный клик —
              <br />
              окно уходит в иконку.
            </h2>

            <p className="section-desc">
              Прокрутите страницу вниз или нажмите на активную 3D-иконку DockFlow:
              окно macOS плавно изгибается, сужается в воронку и
              перетекает прямо в слот Dock.
            </p>

            <div className="control-card">
              <div className="control-card__row">
                <button
                  type="button"
                  onClick={handleToggleMinimize}
                  className="btn btn--primary btn--sm"
                >
                  {isMinimized ? (
                    <>
                      <Maximize2 size={15} aria-hidden="true" />
                      <span>Развернуть окно</span>
                    </>
                  ) : (
                    <>
                      <Minimize2 size={15} aria-hidden="true" />
                      <span>Свернуть в Dock</span>
                    </>
                  )}
                </button>

                <button
                  type="button"
                  onClick={handleReplay}
                  className="btn btn--subtle btn--sm"
                  title="Повторить анимацию Джинна"
                >
                  <RotateCcw size={15} aria-hidden="true" />
                  <span>Повторить</span>
                </button>
              </div>

              <div className="phase-strip" aria-hidden="true">
                {PHASES.map((ph, i) => {
                  const active = i === phaseIdx;
                  const passed = i < phaseIdx;
                  return (
                    <span
                      key={ph.label}
                      className={`phase-chip ${active ? 'is-active' : ''} ${
                        passed ? 'is-passed' : ''
                      }`}
                    >
                      {ph.label}
                    </span>
                  );
                })}
              </div>

              <div className="scrubber">
                <div className="scrubber__header">
                  <span>Фаза 3D-деформации</span>
                  <span ref={pctLabelRef} className="mono">
                    0%
                  </span>
                </div>
                <input
                  ref={sliderRef}
                  type="range"
                  min={0}
                  max={100}
                  defaultValue={0}
                  aria-label="Фаза деформации окна эффектом Джинна"
                  onChange={(e) => handleScrub(Number(e.target.value))}
                  className="scrubber__input"
                />
              </div>

              {manualState !== 'scroll' && (
                <button
                  type="button"
                  onClick={handleReturnToScroll}
                  className="text-link"
                >
                  Вернуть синхронизацию с прокруткой
                </button>
              )}
            </div>
          </div>

          <div className="stage-viewport-slot stage-viewport-slot--interactive">
            <button
              type="button"
              onClick={handleToggleMinimize}
              className="dock-hotspot-pill"
              aria-label="Кликнуть по активной иконке Dock для сворачивания или разворачивания"
            >
              <span className="dock-hotspot-pill__dot" aria-hidden="true" />
              <span>
                {isMinimized
                  ? 'Клик по 3D-иконке DockFlow — развернуть окно'
                  : 'Клик по 3D-иконке DockFlow — свернуть эффектом Джинна'}
              </span>
            </button>
          </div>
        </div>
      </div>
    </section>
  );
}
