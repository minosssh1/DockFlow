import { useEffect, useState } from 'react';
import { RotateCcw, X } from 'lucide-react';
import {
  SMART_CLOSE_SCENARIOS,
  type SmartCloseScenarioId,
} from '../data/dockflowData';
import { stageBridge } from '../scene/stageBridge';

export function SmartCloseSection() {
  const [scenarioId, setScenarioId] = useState<SmartCloseScenarioId>('standard');
  const [closed, setClosed] = useState(false);

  useEffect(() => {
    return stageBridge.subscribeUIKey('smartClose', () => {
      setScenarioId(stageBridge.state.smartCloseScenario);
      setClosed(stageBridge.state.smartCloseClosed);
    });
  }, []);

  const active =
    SMART_CLOSE_SCENARIOS.find((s) => s.id === scenarioId) ??
    SMART_CLOSE_SCENARIOS[0];

  const handleSelectScenario = (id: SmartCloseScenarioId) => {
    setScenarioId(id);
    setClosed(false);
    stageBridge.update({ smartCloseScenario: id, smartCloseClosed: false }, true);
    stageBridge.triggerIconBounce(id === 'standard' ? 1 : 4);
  };

  const handleToggleClose = () => {
    const next = !closed;
    setClosed(next);
    stageBridge.update(
      { smartCloseScenario: scenarioId, smartCloseClosed: next },
      true
    );
    stageBridge.triggerIconBounce(scenarioId === 'standard' ? 1 : 4);
    stageBridge.triggerHapticPulse();
  };

  return (
    <section
      id="smart-close"
      className="section section--runway-md section--smart-close"
      data-section-index="2"
    >
      <div className="sticky-stage">
        <div className="container split-stage">
          <div className="stage-panel text-blur-zone reveal-block">
            <div className="section-kicker">
              <span className="section-kicker__num">03</span>
              <span>Умное закрытие по крестику (⌘Q)</span>
            </div>

            <h2 className="section-title">
              Закрыли последнее окно —
              <br />
              процесс завершён.
            </h2>

            <p className="section-desc">
              Обычные приложения больше не висят в памяти с горящей точкой в Dock.
              Вкладки браузеров сохраняются, а программы из списка исключений
              продолжают спокойно работать в фоне.
            </p>

            <div className="segmented-tabs" role="tablist" aria-label="Сценарий закрытия">
              {SMART_CLOSE_SCENARIOS.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  role="tab"
                  aria-selected={scenarioId === item.id}
                  onClick={() => handleSelectScenario(item.id)}
                  className={`segmented-tabs__btn ${
                    scenarioId === item.id ? 'is-active' : ''
                  }`}
                >
                  <span className="segmented-tabs__app">{item.appName}</span>
                  <span className="segmented-tabs__tag">{item.badge}</span>
                </button>
              ))}
            </div>

            <div className="control-card">
              <div className="smart-action-row">
                <button
                  type="button"
                  onClick={handleToggleClose}
                  className={`btn ${closed ? 'btn--subtle' : 'btn--close'} btn--sm`}
                >
                  {closed ? (
                    <>
                      <RotateCcw size={15} aria-hidden="true" />
                      <span>Открыть окно {active.appName}</span>
                    </>
                  ) : (
                    <>
                      <span className="macos-close-dot" aria-hidden="true">
                        <X size={10} strokeWidth={3} />
                      </span>
                      <span>{active.actionLabel}</span>
                    </>
                  )}
                </button>
              </div>

              <div className="smart-state-readout" aria-live="polite">
                <div className="smart-state-readout__head">
                  <span
                    className={`status-led ${
                      !closed || active.dockDotStaysOn ? 'is-on' : 'is-off'
                    }`}
                    aria-hidden="true"
                  />
                  <strong>
                    {!closed
                      ? `${active.appName} открыт на экране`
                      : active.resultTitle}
                  </strong>
                </div>
                <p>
                  {!closed
                    ? `Нажмите на крестик или кликните по 3D-иконке ${active.appName} в Dock, чтобы закрыть окно и увидеть реакцию индикатора.`
                    : active.resultDetail}
                </p>
              </div>
            </div>
          </div>

          <div className="stage-viewport-slot stage-viewport-slot--interactive">
            <div className="stage-hud-strip">
              <div className="stage-hud-strip__cell">
                <span className="stage-hud-strip__label">Окно</span>
                <span className="stage-hud-strip__val">
                  {closed ? `${active.appName} закрыто` : `${active.appName} активно`}
                </span>
              </div>
              <div className="stage-hud-strip__divider" aria-hidden="true" />
              <div className="stage-hud-strip__cell">
                <span className="stage-hud-strip__label">Индикатор в Dock</span>
                <span
                  className={`stage-hud-strip__val ${
                    !closed || active.dockDotStaysOn ? 'is-active' : 'is-dim'
                  }`}
                >
                  {!closed
                    ? 'Горит (активно)'
                    : active.dockDotStaysOn
                      ? 'Горит (фон активен)'
                      : 'Погас (⌘Q завершено)'}
                </span>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
