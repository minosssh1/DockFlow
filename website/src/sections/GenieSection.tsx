import { useEffect, useState } from 'react';
import { RotateCcw, Minimize2, Maximize2 } from 'lucide-react';
import { stageBridge } from '../scene/stageBridge';

const PHASES = [
  { label: 'Окно', threshold: 0 },
  { label: 'Изгиб', threshold: 25 },
  { label: 'Воронка', threshold: 58 },
  { label: 'В иконке', threshold: 88 },
] as const;

export function GenieSection() {
  const [manualState, setManualState] = useState<'scroll' | 'minimized' | 'expanded'>('scroll');
  const [sliderVal, setSliderVal] = useState(0);

  useEffect(() => {
    const syncScroll = stageBridge.subscribe(() => {
      if (stageBridge.state.genieManualTarget === null) {
        const pct = Math.round(stageBridge.state.genieScrollProgress * 100);
        setSliderVal((prev) => (Math.abs(prev - pct) >= 1 ? pct : prev));
      }
    });

    const syncUI = stageBridge.subscribeUI(() => {
      const m = stageBridge.state.genieManualTarget;
      if (m !== null) {
        setManualState(m > 0.5 ? 'minimized' : 'expanded');
        setSliderVal(Math.round(m * 100));
      } else {
        setManualState('scroll');
      }
    });

    return () => {
      syncScroll();
      syncUI();
    };
  }, []);

  const handleToggleMinimize = () => {
    const currentlyMinimized =
      manualState === 'minimized' || (manualState === 'scroll' && sliderVal > 55);
    const nextVal = currentlyMinimized ? 0 : 1;
    setManualState(currentlyMinimized ? 'expanded' : 'minimized');
    setSliderVal(nextVal * 100);
    stageBridge.update({ genieManualTarget: nextVal }, true);
    stageBridge.triggerIconBounce(2);
    stageBridge.triggerHapticPulse();
  };

  const handleReplay = () => {
    setManualState('expanded');
    setSliderVal(0);
    stageBridge.update({ genieManualTarget: 0 }, true);
    window.setTimeout(() => {
      setManualState('minimized');
      setSliderVal(100);
      stageBridge.update({ genieManualTarget: 1 }, true);
      stageBridge.triggerIconBounce(2);
      stageBridge.triggerHapticPulse();
    }, 420);
  };

  const handleScrub = (val: number) => {
    setManualState(val > 50 ? 'minimized' : 'expanded');
    setSliderVal(val);
    stageBridge.update({ genieManualTarget: val / 100 });
  };

  const handleReturnToScroll = () => {
    setManualState('scroll');
    stageBridge.update({ genieManualTarget: null }, true);
  };

  const isMinimized =
    manualState === 'minimized' || (manualState === 'scroll' && sliderVal > 55);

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
              Прокрутите страницу вниз или нажмите на активную 3D-иконку DockFlow
              справа: окно macOS плавно изгибается, сужается в воронку и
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
                  const nextT = PHASES[i + 1]?.threshold ?? 101;
                  const active = sliderVal >= ph.threshold && sliderVal < nextT;
                  const passed = sliderVal >= nextT;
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
                  <span className="mono">{sliderVal}%</span>
                </div>
                <input
                  type="range"
                  min={0}
                  max={100}
                  value={sliderVal}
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
