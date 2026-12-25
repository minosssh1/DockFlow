import { useEffect, useRef, useState } from 'react';
import { Check, Mouse, Shield, Sparkles, RefreshCw, Globe } from 'lucide-react';
import {
  DEFAULT_EXCLUSIONS,
  DOCKFLOW_META,
  LOCALE_PREVIEWS,
  MIDDLE_CLICK_ACTIONS,
  type MiddleClickActionId,
  type SupportedLocale,
} from '../data/dockflowData';
import { stageBridge } from '../scene/stageBridge';
import { assetUrl } from '../utils/assetUrl';

const MINI_DOCK_APPS = [
  { id: 'finder', name: 'Finder', icon: assetUrl('assets/icons/finder.png'), dockIdx: 0 },
  { id: 'safari', name: 'Safari', icon: assetUrl('assets/icons/safari.png'), dockIdx: 1 },
  { id: 'terminal', name: 'Терминал', icon: assetUrl('assets/icons/terminal.png'), dockIdx: 3 },
  { id: 'notes', name: 'Заметки', icon: assetUrl('assets/icons/notes.png'), dockIdx: 2 },
] as const;

export function FeaturesSection() {
  const [middleAction, setMiddleAction] =
    useState<MiddleClickActionId>('newWindow');
  const [dockEventLog, setDockEventLog] = useState<string>(
    'Нажмите на любую иконку выше или кликните колёсиком'
  );
  const [activeMiniApp, setActiveMiniApp] = useState<string | null>(null);

  const [excludedIds, setExcludedIds] = useState<string[]>([
    'telegram',
    'discord',
    'spotify',
    'music',
  ]);
  const [hapticWaveKey, setHapticWaveKey] = useState(0);
  const [hapticLevel, setHapticLevel] = useState<'idle' | 'light' | 'deep'>('idle');
  const [hapticCount, setHapticCount] = useState(0);
  const pressTimerRef = useRef<number | null>(null);
  const idleTimerRef = useRef<number | null>(null);
  const isPressingRef = useRef(false);

  useEffect(() => {
    return () => {
      if (pressTimerRef.current !== null) window.clearTimeout(pressTimerRef.current);
      if (idleTimerRef.current !== null) window.clearTimeout(idleTimerRef.current);
    };
  }, []);

  const [locale, setLocale] = useState<SupportedLocale>('ru');

  const currentMiddle =
    MIDDLE_CLICK_ACTIONS.find((a) => a.id === middleAction) ??
    MIDDLE_CLICK_ACTIONS[0];
  const currentLocale =
    LOCALE_PREVIEWS.find((l) => l.code === locale) ?? LOCALE_PREVIEWS[0];

  const handleSelectMiddle = (id: MiddleClickActionId) => {
    setMiddleAction(id);
    stageBridge.update({ middleClickAction: id });
    stageBridge.triggerHapticPulse();
  };

  const handleTriggerMiniApp = (appName: string, dockIdx: number) => {
    setActiveMiniApp(appName);
    stageBridge.triggerIconBounce(dockIdx);
    stageBridge.triggerHapticPulse();

    if (middleAction === 'newWindow') {
      setDockEventLog(`${appName}: открыто новое окно (⌘N)`);
    } else if (middleAction === 'quitApp') {
      setDockEventLog(`${appName}: процесс полностью завершён (⌘Q)`);
    } else if (middleAction === 'hideApp') {
      setDockEventLog(`${appName}: все окна скрыты с экрана (⌘H)`);
    } else {
      setDockEventLog(`${appName}: перехват средней кнопки отключён`);
    }
  };

  const handleToggleExclusion = (id: string) => {
    setExcludedIds((prev) =>
      prev.includes(id) ? prev.filter((item) => item !== id) : [...prev, id]
    );
    stageBridge.triggerIconBounce(4);
    stageBridge.triggerHapticPulse();
  };

  const handleHapticDown = () => {
    isPressingRef.current = true;
    if (idleTimerRef.current !== null) {
      window.clearTimeout(idleTimerRef.current);
      idleTimerRef.current = null;
    }
    setHapticLevel('light');
    setHapticWaveKey((k) => k + 1);
    setHapticCount((c) => c + 1);
    stageBridge.triggerHapticPulse();

    if (pressTimerRef.current !== null) {
      window.clearTimeout(pressTimerRef.current);
    }
    pressTimerRef.current = window.setTimeout(() => {
      pressTimerRef.current = null;
      if (!isPressingRef.current) return;
      setHapticLevel('deep');
      setHapticWaveKey((k) => k + 1);
      stageBridge.triggerHapticPulse();
    }, 340);
  };

  const handleHapticUp = () => {
    if (!isPressingRef.current) return;
    isPressingRef.current = false;
    if (pressTimerRef.current !== null) {
      window.clearTimeout(pressTimerRef.current);
      pressTimerRef.current = null;
    }
    if (idleTimerRef.current !== null) {
      window.clearTimeout(idleTimerRef.current);
    }
    idleTimerRef.current = window.setTimeout(() => {
      idleTimerRef.current = null;
      setHapticLevel('idle');
    }, 420);
  };

  return (
    <section
      id="features"
      className="section section--features"
      data-section-index="4"
    >
      <div className="container">
        <div className="features-intro reveal-block">
          <div className="section-kicker">
            <span className="section-kicker__num">05</span>
            <span>Возможности</span>
          </div>
          <h2 className="section-title">
            Продумано до каждого
            <br />
            жеста и клика.
          </h2>
        </div>

        {/* Band 1: Wide interactive Middle-Click Dock composer with REAL macOS app icons */}
        <div className="feature-band feature-band--wide reveal-block">
          <div className="feature-band__meta">
            <div className="feature-label">
              <Mouse size={15} aria-hidden="true" />
              <span>Клик колёсиком по Доку</span>
            </div>
            <h3 className="feature-heading">
              Средняя кнопка мыши работает так, как удобно вам.
            </h3>
            <p className="feature-copy">
              Выберите действие для средней кнопки мыши и протестируйте его прямо
              на мини-панели Dock.
            </p>
          </div>

          <div className="middle-click-stage">
            <div
              className="middle-click-pills"
              role="radiogroup"
              aria-label="Действие средней кнопки мыши"
            >
              {MIDDLE_CLICK_ACTIONS.map((act) => (
                <button
                  key={act.id}
                  type="button"
                  role="radio"
                  aria-checked={middleAction === act.id}
                  onClick={() => handleSelectMiddle(act.id)}
                  className={`middle-pill ${
                    middleAction === act.id ? 'is-active' : ''
                  }`}
                >
                  <span>{act.shortLabel}</span>
                  <span className="mono middle-pill__key">{act.shortcut}</span>
                </button>
              ))}
            </div>

            <div className="middle-preview-dock">
              <div className="mini-dock-bar">
                {MINI_DOCK_APPS.map((app) => (
                  <button
                    key={app.id}
                    type="button"
                    onClick={() => handleTriggerMiniApp(app.name, app.dockIdx)}
                    onAuxClick={(e) => {
                      if (e.button === 1) {
                        e.preventDefault();
                        handleTriggerMiniApp(app.name, app.dockIdx);
                      }
                    }}
                    className={`mini-dock-tile ${
                      activeMiniApp === app.name ? 'is-triggered' : ''
                    }`}
                  >
                    <img
                      src={app.icon}
                      alt={app.name}
                      width={42}
                      height={42}
                      className="mini-dock-tile__icon"
                      loading="lazy"
                    />
                    <span className="mini-dock-tile__name">{app.name}</span>
                  </button>
                ))}
              </div>

              <div className="middle-preview-dock__footer">
                <span className="mono middle-preview-dock__badge">
                  {currentMiddle.shortcut}
                </span>
                <span className="middle-preview-dock__log" aria-live="polite">
                  {dockEventLog}
                </span>
              </div>
            </div>
          </div>
        </div>

        {/* Band 2: Clean Exclusions + 2-Stage Force Touch Pad */}
        <div className="feature-split reveal-block">
          <div className="feature-band feature-band--exclusions">
            <div className="feature-label">
              <Shield size={15} aria-hidden="true" />
              <span>Список исключений</span>
            </div>
            <h3 className="feature-heading">
              Фоновые приложения под защитой.
            </h3>
            <p className="feature-copy">
              Отметьте мессенджеры и плееры в один клик — или выберите любую
              программу с диска. Они не завершатся при закрытии окна.
            </p>

            <div className="exclusions-list">
              {DEFAULT_EXCLUSIONS.map((app) => {
                const isExcluded = excludedIds.includes(app.id);
                return (
                  <button
                    key={app.id}
                    type="button"
                    onClick={() => handleToggleExclusion(app.id)}
                    className={`exclusion-row ${isExcluded ? 'is-protected' : ''}`}
                    aria-pressed={isExcluded}
                  >
                    <span className="exclusion-row__name">{app.name}</span>
                    <span className="exclusion-row__state">
                      {isExcluded ? (
                        <>
                          <Check size={14} aria-hidden="true" />
                          <span>В фоне</span>
                        </>
                      ) : (
                        <span>Завершать</span>
                      )}
                    </span>
                  </button>
                );
              })}
            </div>
          </div>

          <div className="feature-band feature-band--haptic">
            <div className="feature-label">
              <Sparkles size={15} aria-hidden="true" />
              <span>Force Touch Haptic</span>
            </div>
            <h3 className="feature-heading">Тактильный отклик трекпада.</h3>
            <p className="feature-copy">
              Короткий клик или удержание на площадке имитирует отклик Taptic
              Engine при сворачивании и закрытии окон.
            </p>

            <button
              type="button"
              onPointerDown={handleHapticDown}
              onPointerUp={handleHapticUp}
              onPointerCancel={handleHapticUp}
              onPointerLeave={handleHapticUp}
              className={`haptic-pad ${
                hapticLevel === 'deep'
                  ? 'is-deep'
                  : hapticLevel === 'light'
                    ? 'is-light'
                    : ''
              }`}
              aria-label="Проверить тактильный отклик Force Touch"
            >
              {hapticCount > 0 && (
                <>
                  <span
                    key={`r1-${hapticWaveKey}`}
                    className="haptic-pad__ring"
                    aria-hidden="true"
                  />
                  <span
                    key={`r2-${hapticWaveKey}`}
                    className="haptic-pad__ring haptic-pad__ring--outer"
                    aria-hidden="true"
                  />
                </>
              )}
              <span className="haptic-pad__core" aria-hidden="true" />
              <span className="haptic-pad__label">
                {hapticLevel === 'deep'
                  ? 'Глубокий отклик Force Touch'
                  : hapticLevel === 'light'
                    ? 'Тактильный импульс отправлен'
                    : 'Нажмите или удерживайте'}
              </span>
              <span className="mono haptic-pad__sub">
                Отклик трекпада · импульсов: {hapticCount}
              </span>
            </button>
          </div>
        </div>

        {/* Band 3: Plain-language Updates + 4 Languages */}
        <div className="feature-strip reveal-block">
          <div className="feature-band feature-band--updates">
            <div className="feature-label">
              <RefreshCw size={15} aria-hidden="true" />
              <span>Обновления в приложении</span>
            </div>
            <h3 className="feature-heading">
              Всегда свежая версия без лишних шагов.
            </h3>
            <p className="feature-copy">
              DockFlow сам проверяет выход новых версий и предлагает обновиться в
              один клик прямо из меню — ничего не нужно искать и скачивать вручную.
            </p>
            <div className="tech-specs-line">
              <span className="mono">v{DOCKFLOW_META.version}</span>
              <span className="mono">Обновление в 1 клик</span>
              <span className="mono">0.0% CPU в фоне</span>
            </div>
          </div>

          <div className="feature-band feature-band--locales">
            <div className="feature-label">
              <Globe size={15} aria-hidden="true" />
              <span>Локализация · 4 языка</span>
            </div>

            <div
              className="locale-pills"
              role="tablist"
              aria-label="Язык интерфейса DockFlow"
            >
              {LOCALE_PREVIEWS.map((item) => (
                <button
                  key={item.code}
                  type="button"
                  role="tab"
                  aria-selected={locale === item.code}
                  onClick={() => setLocale(item.code)}
                  className={`locale-pill ${locale === item.code ? 'is-active' : ''}`}
                >
                  {item.label}
                </button>
              ))}
            </div>

            <div className="locale-preview-box">
              <div className="locale-preview-box__row">
                <span className="locale-preview-box__tag">
                  {currentLocale.tabRules}
                </span>
                <span className="locale-preview-box__ax mono">
                  <span className="ax-dot" aria-hidden="true" />
                  {currentLocale.axActive}
                </span>
              </div>
              <div className="locale-preview-box__line">
                {currentLocale.genieTitle}
              </div>
              <div className="locale-preview-box__line locale-preview-box__line--dim">
                {currentLocale.quitTitle}
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
