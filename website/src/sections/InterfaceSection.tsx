import { useEffect, useRef, useState } from 'react';
import { Check, Plus, RefreshCw, X } from 'lucide-react';
import {
  DEFAULT_EXCLUSIONS,
  DOCKFLOW_META,
  INTERFACE_TABS,
  MIDDLE_CLICK_ACTIONS,
  type InterfaceTabId,
  type MiddleClickActionId,
} from '../data/dockflowData';
import { stageBridge } from '../scene/stageBridge';

export function InterfaceSection() {
  const [activeId, setActiveId] = useState<InterfaceTabId>('rules');
  const [focusedRow, setFocusedRow] = useState<number | null>(null);

  // Live interactive macOS DockFlow popover state
  const [genieEnabled, setGenieEnabled] = useState(true);
  const [quitOnClose, setQuitOnClose] = useState(true);
  const [hapticEnabled, setHapticEnabled] = useState(true);
  const [middleAction, setMiddleAction] =
    useState<MiddleClickActionId>('newWindow');

  const [excluded, setExcluded] = useState<string[]>([
    'telegram',
    'discord',
    'spotify',
    'music',
  ]);

  const [launchAtLogin, setLaunchAtLogin] = useState(true);
  const [showOnStart, setShowOnStart] = useState(false);
  const [diagLog, setDiagLog] = useState(false);
  const [checkFreq, setCheckFreq] = useState<'daily' | 'weekly' | 'manual'>('daily');
  const [appLang, setAppLang] = useState<'ru' | 'en' | 'zh' | 'uk'>('ru');
  const [updateStatus, setUpdateStatus] = useState<'idle' | 'checking' | 'fresh'>('idle');
  const updateTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (updateTimerRef.current !== null) {
        window.clearTimeout(updateTimerRef.current);
      }
    };
  }, []);

  const activeTab =
    INTERFACE_TABS.find((t) => t.id === activeId) ?? INTERFACE_TABS[0];

  const toggleExclusion = (id: string) => {
    setExcluded((prev) =>
      prev.includes(id) ? prev.filter((item) => item !== id) : [...prev, id]
    );
    stageBridge.triggerHapticPulse();
  };

  const handleCheckUpdate = () => {
    if (updateTimerRef.current !== null) {
      window.clearTimeout(updateTimerRef.current);
    }
    setUpdateStatus('checking');
    updateTimerRef.current = window.setTimeout(() => {
      updateTimerRef.current = null;
      setUpdateStatus('fresh');
    }, 680);
  };

  return (
    <section
      id="interface"
      className="section section--interface"
      data-section-index="3"
    >
      <div className="container interface-layout">
        <div className="interface-header text-blur-zone reveal-block">
          <div className="section-kicker">
            <span className="section-kicker__num">04</span>
            <span>Интерфейс DockFlow</span>
          </div>

          <h2 className="section-title">
            Нативная панель
            <br />
            в строке меню macOS.
          </h2>

          <p className="section-desc">
            Попробуйте реальную логику окна прямо здесь: переключайте вкладки,
            тумблеры, исключения и настройки — панель автоматически подстраивается
            под светлую или тёмную тему macOS.
          </p>

          <ul className="interface-highlights">
            {activeTab.highlights.map((item, idx) => {
              const isFocused = focusedRow === idx;
              return (
                <li key={item.label}>
                  <button
                    type="button"
                    onPointerEnter={(e) => {
                      if (e.pointerType === 'mouse') setFocusedRow(idx);
                    }}
                    onPointerLeave={(e) => {
                      if (e.pointerType === 'mouse') setFocusedRow(null);
                    }}
                    onClick={() => setFocusedRow(isFocused ? null : idx)}
                    className={`interface-highlights__btn ${
                      isFocused ? 'is-focused' : ''
                    }`}
                  >
                    <span className="interface-highlights__title">
                      {item.label}
                    </span>
                    <span className="interface-highlights__detail">
                      {item.detail}
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
        </div>

        <div className="interface-showcase reveal-block">
          {/* Native macOS Menu Bar Anchor */}
          <div className="menubar-strip" aria-hidden="true">
            <span className="menubar-strip__left">Finder · File · Edit</span>
            <span className="menubar-strip__right">
              <span className="menubar-strip__pill">
                <span className="menubar-mini-mark" />
                <span>DockFlow</span>
              </span>
              <span className="mono">AX</span>
            </span>
          </div>

          {/* LIVE INTERACTIVE THEME-AWARE DOCKFLOW MACOS POPOVER */}
          <div className="live-popover" role="region" aria-label="Интерактивная панель DockFlow">
            <div className="live-popover__top">
              <div className="live-popover__brand">
                <strong>DockFlow</strong>
                <span className="mono">v{DOCKFLOW_META.version}</span>
              </div>

              <div className="live-popover__tabs" role="tablist">
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeId === 'rules'}
                  onClick={() => {
                    setActiveId('rules');
                    setFocusedRow(null);
                  }}
                  className={`live-popover__tab ${activeId === 'rules' ? 'is-active' : ''}`}
                >
                  Правила
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeId === 'exclusions'}
                  onClick={() => {
                    setActiveId('exclusions');
                    setFocusedRow(null);
                  }}
                  className={`live-popover__tab ${activeId === 'exclusions' ? 'is-active' : ''}`}
                >
                  Исключения ({excluded.length})
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeId === 'system'}
                  onClick={() => {
                    setActiveId('system');
                    setFocusedRow(null);
                  }}
                  className={`live-popover__tab ${activeId === 'system' ? 'is-active' : ''}`}
                >
                  Система
                </button>
              </div>
            </div>

            <div className="live-popover__body">
              {activeId === 'rules' && (
                <div className="live-popover__stack">
                  <div
                    className={`mac-setting-row ${focusedRow === 0 ? 'is-spotlight' : ''}`}
                  >
                    <div className="mac-setting-row__text">
                      <strong>Эффект Джинна в Доке</strong>
                      <span>
                        Клик по иконке активного приложения плавно сворачивает окно
                      </span>
                    </div>
                    <button
                      type="button"
                      role="switch"
                      aria-checked={genieEnabled}
                      aria-label="Эффект Джинна в Доке"
                      onClick={() => setGenieEnabled((v) => !v)}
                      className={`mac-switch ${genieEnabled ? 'is-on' : ''}`}
                    >
                      <span className="mac-switch__knob" />
                    </button>
                  </div>

                  <div
                    className={`mac-setting-row ${focusedRow === 1 ? 'is-spotlight' : ''}`}
                  >
                    <div className="mac-setting-row__text">
                      <strong>Полное закрытие по крестику (⌘Q)</strong>
                      <span>
                        Завершает приложение при закрытии последнего окна. Вкладки сохраняются.
                      </span>
                    </div>
                    <button
                      type="button"
                      role="switch"
                      aria-checked={quitOnClose}
                      aria-label="Полное закрытие по крестику"
                      onClick={() => setQuitOnClose((v) => !v)}
                      className={`mac-switch ${quitOnClose ? 'is-on' : ''}`}
                    >
                      <span className="mac-switch__knob" />
                    </button>
                  </div>

                  <div
                    className={`mac-setting-row ${focusedRow === 2 ? 'is-spotlight' : ''}`}
                  >
                    <div className="mac-setting-row__text">
                      <strong>Тактильный отклик (Haptic)</strong>
                      <span>
                        Мягкий отклик трекпада Force Touch при сворачивании и закрытии
                      </span>
                    </div>
                    <button
                      type="button"
                      role="switch"
                      aria-checked={hapticEnabled}
                      aria-label="Тактильный отклик"
                      onClick={() => {
                        setHapticEnabled((v) => !v);
                        stageBridge.triggerHapticPulse();
                      }}
                      className={`mac-switch ${hapticEnabled ? 'is-on' : ''}`}
                    >
                      <span className="mac-switch__knob" />
                    </button>
                  </div>

                  <div
                    className={`mac-setting-block ${focusedRow === 2 ? 'is-spotlight' : ''}`}
                  >
                    <strong>Клик колёсиком по Доку</strong>
                    <div className="mac-seg-bar" role="radiogroup">
                      {MIDDLE_CLICK_ACTIONS.map((act) => (
                        <button
                          key={act.id}
                          type="button"
                          role="radio"
                          aria-checked={middleAction === act.id}
                          onClick={() => setMiddleAction(act.id)}
                          className={`mac-seg-btn ${
                            middleAction === act.id ? 'is-active' : ''
                          }`}
                        >
                          {act.shortLabel}
                        </button>
                      ))}
                    </div>
                  </div>
                </div>
              )}

              {activeId === 'exclusions' && (
                <div className="live-popover__stack">
                  <div className="mac-excl-header">
                    <p>
                      Эти приложения не завершаются (⌘Q) при закрытии окна и
                      продолжают работать в фоне
                    </p>
                    <button
                      type="button"
                      className="mac-add-btn"
                      onClick={() => {
                        const missing = DEFAULT_EXCLUSIONS.find(
                          (a) => !excluded.includes(a.id)
                        );
                        if (missing) toggleExclusion(missing.id);
                      }}
                    >
                      <Plus size={13} aria-hidden="true" />
                      <span>Добавить…</span>
                    </button>
                  </div>

                  <div className="mac-excl-list">
                    {DEFAULT_EXCLUSIONS.filter((a) => excluded.includes(a.id)).map(
                      (app) => (
                        <div key={app.id} className="mac-excl-item">
                          <span className="mac-excl-item__name">{app.name}</span>
                          <button
                            type="button"
                            onClick={() => toggleExclusion(app.id)}
                            className="mac-excl-item__del"
                            aria-label={`Убрать ${app.name} из исключений`}
                          >
                            <X size={14} />
                          </button>
                        </div>
                      )
                    )}
                    {excluded.length === 0 && (
                      <div className="mac-excl-empty">
                        Список пуст — выберите приложения ниже
                      </div>
                    )}
                  </div>

                  <div className="mac-quick-add">
                    <span className="mac-quick-add__label">Быстрое добавление:</span>
                    <div className="mac-quick-add__pills">
                      {DEFAULT_EXCLUSIONS.map((app) => {
                        const isAdded = excluded.includes(app.id);
                        return (
                          <button
                            key={app.id}
                            type="button"
                            onClick={() => toggleExclusion(app.id)}
                            className={`mac-quick-pill ${isAdded ? 'is-added' : ''}`}
                          >
                            {isAdded && <Check size={12} aria-hidden="true" />}
                            <span>{app.name}</span>
                          </button>
                        );
                      })}
                    </div>
                  </div>
                </div>
              )}

              {activeId === 'system' && (
                <div className="live-popover__stack">
                  <div className="mac-update-card">
                    <div>
                      <strong>
                        {updateStatus === 'checking'
                          ? 'Проверяем обновления…'
                          : updateStatus === 'fresh'
                            ? `Установлена последняя версия v${DOCKFLOW_META.version}`
                            : `Версия v${DOCKFLOW_META.version} актуальна`}
                      </strong>
                      <span>Автоматическая проверка обновлений DockFlow</span>
                    </div>
                    <button
                      type="button"
                      onClick={handleCheckUpdate}
                      className="mac-check-btn"
                      disabled={updateStatus === 'checking'}
                    >
                      <RefreshCw
                        size={13}
                        className={updateStatus === 'checking' ? 'is-spinning' : ''}
                        aria-hidden="true"
                      />
                      <span>Проверить</span>
                    </button>
                  </div>

                  <div className="mac-sys-group">
                    <div className="mac-sys-row">
                      <span>Запуск при входе в систему</span>
                      <button
                        type="button"
                        role="switch"
                        aria-checked={launchAtLogin}
                        onClick={() => setLaunchAtLogin((v) => !v)}
                        className={`mac-switch ${launchAtLogin ? 'is-on' : ''}`}
                      >
                        <span className="mac-switch__knob" />
                      </button>
                    </div>

                    <div className="mac-sys-row">
                      <span>Показывать окно при старте</span>
                      <button
                        type="button"
                        role="switch"
                        aria-checked={showOnStart}
                        onClick={() => setShowOnStart((v) => !v)}
                        className={`mac-switch ${showOnStart ? 'is-on' : ''}`}
                      >
                        <span className="mac-switch__knob" />
                      </button>
                    </div>

                    <div className="mac-sys-row">
                      <span>Проверка обновлений</span>
                      <select
                        value={checkFreq}
                        onChange={(e) =>
                          setCheckFreq(e.target.value as 'daily' | 'weekly' | 'manual')
                        }
                        className="mac-select"
                        aria-label="Частота проверки обновлений"
                      >
                        <option value="daily">Ежедневно</option>
                        <option value="weekly">Еженедельно</option>
                        <option value="manual">Вручную</option>
                      </select>
                    </div>

                    <div className="mac-sys-row">
                      <span>Язык интерфейса</span>
                      <select
                        value={appLang}
                        onChange={(e) =>
                          setAppLang(e.target.value as 'ru' | 'en' | 'zh' | 'uk')
                        }
                        className="mac-select"
                        aria-label="Язык интерфейса"
                      >
                        <option value="ru">Русский</option>
                        <option value="en">English</option>
                        <option value="zh">简体中文</option>
                        <option value="uk">Українська</option>
                      </select>
                    </div>

                    <div className="mac-sys-row">
                      <span>Диагностический журнал</span>
                      <button
                        type="button"
                        role="switch"
                        aria-checked={diagLog}
                        onClick={() => setDiagLog((v) => !v)}
                        className={`mac-switch ${diagLog ? 'is-on' : ''}`}
                      >
                        <span className="mac-switch__knob" />
                      </button>
                    </div>
                  </div>
                </div>
              )}
            </div>

            <div className="live-popover__foot">
              <span className="live-popover__ax mono">
                <span className="ax-dot" aria-hidden="true" />
                AX активен
              </span>
              <span className="live-popover__quit">Завершить (⌘Q)</span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
