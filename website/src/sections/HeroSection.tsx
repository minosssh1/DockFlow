import { ArrowDownRight, Download, Hand } from 'lucide-react';
import { DOCKFLOW_META } from '../data/dockflowData';
import { stageBridge } from '../scene/stageBridge';

export function HeroSection() {
  const handleQuickGenie = () => {
    const cur = stageBridge.state.genieManualTarget ?? 0;
    const next = cur > 0.5 ? 0 : 1;
    stageBridge.update({ genieManualTarget: next }, true);
    stageBridge.triggerIconBounce(2);
    stageBridge.triggerHapticPulse();
  };

  return (
    <section id="hero" className="section section--hero" data-section-index="0">
      <div className="container hero-grid">
        <div className="hero-copy text-blur-zone">
          <h1 className="hero-title">
            Управление окнами
            <br />
            <span className="hero-title__muted">на новом уровне.</span>
          </h1>

          <p className="hero-lead">
            DockFlow возвращает логичное поведение Dock в macOS: сворачивайте окна
            повторным кликом с эффектом Джинна, закрывайте приложения целиком по
            крестику и оставляйте нужные программы в фоне.
          </p>

          <div className="hero-actions">
            <a
              href={DOCKFLOW_META.dmgUrl}
              rel="noopener noreferrer"
              className="btn btn--primary"
            >
              <Download size={17} strokeWidth={2} aria-hidden="true" />
              <span>Скачать для macOS</span>
              <span className="btn__meta">v{DOCKFLOW_META.version}</span>
            </a>

            <a href="#genie" className="btn btn--ghost">
              <span>Посмотреть возможности</span>
              <ArrowDownRight size={17} strokeWidth={1.8} aria-hidden="true" />
            </a>
          </div>

          <div className="hero-specs" role="list" aria-label="Системные требования">
            <span className="hero-specs__item" role="listitem">
              macOS 14.0+
            </span>
            <span className="hero-specs__sep" aria-hidden="true">
              /
            </span>
            <span className="hero-specs__item" role="listitem">
              Apple Silicon &amp; Intel
            </span>
            <span className="hero-specs__sep" aria-hidden="true">
              /
            </span>
            <span className="hero-specs__item" role="listitem">
              MIT · Open Source
            </span>
          </div>

          <button
            type="button"
            onClick={handleQuickGenie}
            className="hero-interactive-cue"
          >
            <Hand size={14} aria-hidden="true" />
            <span>
              Потяните 3D-сцену, чтобы покрутить, или нажмите на иконку Dock
            </span>
          </button>
        </div>

        <div className="hero-stage-spacer" aria-hidden="true" />
      </div>
    </section>
  );
}
