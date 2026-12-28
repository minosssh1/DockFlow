import { useEffect, useState } from 'react';
import { ArrowUpRight, CodeXml, Download, MoveHorizontal } from 'lucide-react';
import { DOCKFLOW_META, INSTALL_STEPS } from '../data/dockflowData';
import { stageBridge } from '../scene/stageBridge';
import { assetUrl } from '../utils/assetUrl';

export function DownloadSection() {
  const [dragging, setDragging] = useState(false);

  useEffect(() => {
    return stageBridge.subscribeUIKey('monolithDragging', () => {
      setDragging(stageBridge.state.monolithDragging);
    });
  }, []);

  return (
    <section
      id="download"
      className="section section--download"
      data-section-index="5"
    >
      <div className="container download-layout">
        <div className="download-content text-blur-zone reveal-block">
          <div className="section-kicker">
            <span className="section-kicker__num">06</span>
            <span>Установить DockFlow</span>
          </div>

          <h2 className="download-title">
            Готово к работе
            <br />
            за одну минуту.
          </h2>

          <p className="download-lead">
            Нативное приложение на Swift без фоновых опросов процессора.
            Свободный исходный код под лицензией MIT.
          </p>

          <div className="download-actions">
            <a
              href={DOCKFLOW_META.dmgUrl}
              rel="noopener noreferrer"
              className="btn btn--primary btn--lg"
            >
              <Download size={18} strokeWidth={2} aria-hidden="true" />
              <span>Скачать для macOS</span>
              <span className="btn__meta">v{DOCKFLOW_META.version}</span>
            </a>

            <a
              href={DOCKFLOW_META.releasesUrl}
              target="_blank"
              rel="noopener noreferrer"
              className="btn btn--ghost btn--lg"
            >
              <span>GitHub Releases</span>
              <ArrowUpRight size={17} aria-hidden="true" />
            </a>
          </div>

          <p className="download-req mono">{DOCKFLOW_META.requirementsFull}</p>

          <div className="download-checksum">
            <div className="download-checksum__head">
              <span className="download-checksum__label mono">SHA-256 · DockFlow-Installer.dmg</span>
              <a
                href={DOCKFLOW_META.dmgSha256Url}
                target="_blank"
                rel="noopener noreferrer"
                className="download-checksum__link"
              >
                .sha256 ↗
              </a>
            </div>
            <code className="download-checksum__hash mono">{DOCKFLOW_META.dmgSha256}</code>
            <span className="download-checksum__hint mono">
              shasum -a 256 DockFlow-Installer.dmg
            </span>
          </div>

          <ol className="install-steps">
            {INSTALL_STEPS.map((step) => (
              <li key={step.num} className="install-steps__item">
                <span className="install-steps__num mono">{step.num}</span>
                <div>
                  <strong className="install-steps__title">{step.title}</strong>
                  <p className="install-steps__text">{step.text}</p>
                </div>
              </li>
            ))}
          </ol>

          <footer className="site-footer">
            <div className="site-footer__links">
              <a
                href={DOCKFLOW_META.repoUrl}
                target="_blank"
                rel="noopener noreferrer"
                className="footer-link"
              >
                <CodeXml size={15} aria-hidden="true" />
                <span>Исходный код на GitHub</span>
              </a>
              <a
                href={DOCKFLOW_META.licenseUrl}
                target="_blank"
                rel="noopener noreferrer"
                className="footer-link"
              >
                <span>{DOCKFLOW_META.license}</span>
              </a>
              <a
                href={DOCKFLOW_META.issuesUrl}
                target="_blank"
                rel="noopener noreferrer"
                className="footer-link"
              >
                <span>Сообщить о баге</span>
              </a>
            </div>
            <p className="site-footer__credit">
              DockFlow · Copyright © 2026 minosssh1 · Основано на DockMinimizer
              (JackTonyMa)
            </p>
          </footer>
        </div>

        <div className="download-sculpture-slot">
          <img
            src={assetUrl('assets/dockflow-icon.png')}
            alt=""
            width={240}
            height={240}
            className="download-sculpture-fallback"
            loading="lazy"
            decoding="async"
          />
          <div
            className={`monolith-inspect-pill ${dragging ? 'is-dragging' : ''}`}
            aria-hidden="true"
          >
            <MoveHorizontal size={14} />
            <span>
              {dragging
                ? 'Вращение 3D-модели…'
                : 'Потяните 3D-модель, чтобы осмотреть геометрию'}
            </span>
          </div>
        </div>
      </div>
    </section>
  );
}
