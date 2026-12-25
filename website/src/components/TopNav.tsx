import { useEffect, useState } from 'react';
import { Menu, Moon, Sun, X } from 'lucide-react';
import { DOCKFLOW_META } from '../data/dockflowData';
import { stageBridge, type ResolvedTheme } from '../scene/stageBridge';

const NAV_ITEMS = [
  { href: '#genie', label: 'Эффект Джинна' },
  { href: '#smart-close', label: 'Умное закрытие' },
  { href: '#interface', label: 'Интерфейс' },
  { href: '#features', label: 'Возможности' },
];

export function TopNav() {
  const [theme, setTheme] = useState<ResolvedTheme>(() =>
    document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light'
  );
  const [menuOpen, setMenuOpen] = useState(false);

  useEffect(() => {
    stageBridge.update({ theme: document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light' });

    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    const onSystemChange = (e: MediaQueryListEvent) => {
      let saved: ResolvedTheme | null = null;
      try {
        const raw = localStorage.getItem('dockflow-theme');
        saved = raw === 'dark' || raw === 'light' ? raw : null;
      } catch {
        saved = null;
      }
      if (saved === null) {
        const next: ResolvedTheme = e.matches ? 'dark' : 'light';
        document.documentElement.dataset.theme = next;
        setTheme(next);
        stageBridge.update({ theme: next });
      }
    };
    mq.addEventListener('change', onSystemChange);
    return () => mq.removeEventListener('change', onSystemChange);
  }, []);

  useEffect(() => {
    if (!menuOpen) return;
    const onResize = () => {
      if (window.innerWidth > 1024) setMenuOpen(false);
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setMenuOpen(false);
    };
    window.addEventListener('resize', onResize, { passive: true });
    window.addEventListener('keydown', onKeyDown);
    return () => {
      window.removeEventListener('resize', onResize);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [menuOpen]);

  const toggleTheme = () => {
    const next: ResolvedTheme = theme === 'dark' ? 'light' : 'dark';
    document.documentElement.dataset.theme = next;
    try {
      localStorage.setItem('dockflow-theme', next);
    } catch {
      // ignore storage errors
    }
    setTheme(next);
    stageBridge.update({ theme: next });
  };

  return (
    <header className="top-nav">
      <div className="top-nav__inner">
        <a
          href="#hero"
          className="top-nav__brand"
          aria-label="DockFlow — наверх"
          onClick={() => setMenuOpen(false)}
        >
          <span className="top-nav__mark" aria-hidden="true">
            <span className="top-nav__mark-win" />
            <span className="top-nav__mark-dock" />
          </span>
          <span className="top-nav__name">DockFlow</span>
          <span className="top-nav__version">v{DOCKFLOW_META.version}</span>
        </a>

        <nav className="top-nav__links" aria-label="Навигация по секциям">
          {NAV_ITEMS.map((item) => (
            <a key={item.href} href={item.href} className="top-nav__link">
              {item.label}
            </a>
          ))}
        </nav>

        <div className="top-nav__actions">
          <button
            type="button"
            onClick={toggleTheme}
            className="top-nav__theme-btn"
            aria-label={
              theme === 'dark'
                ? 'Переключить на светлую тему'
                : 'Переключить на тёмную тему'
            }
            title={theme === 'dark' ? 'Светлая тема' : 'Тёмная тема'}
          >
            {theme === 'dark' ? (
              <Sun size={15} aria-hidden="true" />
            ) : (
              <Moon size={15} aria-hidden="true" />
            )}
          </button>

          <a
            href={DOCKFLOW_META.repoUrl}
            target="_blank"
            rel="noopener noreferrer"
            className="top-nav__ghost"
          >
            GitHub
          </a>
          <a
            href={DOCKFLOW_META.dmgUrl}
            rel="noopener noreferrer"
            className="top-nav__cta"
          >
            Скачать
          </a>

          <button
            type="button"
            onClick={() => setMenuOpen((v) => !v)}
            className="top-nav__menu-btn"
            aria-expanded={menuOpen}
            aria-controls="mobile-nav-drawer"
            aria-label={menuOpen ? 'Закрыть меню' : 'Открыть меню'}
          >
            {menuOpen ? <X size={16} aria-hidden="true" /> : <Menu size={16} aria-hidden="true" />}
          </button>
        </div>
      </div>

      {menuOpen && (
        <nav
          id="mobile-nav-drawer"
          className="mobile-nav-drawer"
          aria-label="Мобильная навигация"
        >
          {NAV_ITEMS.map((item) => (
            <a
              key={item.href}
              href={item.href}
              className="mobile-nav-drawer__link"
              onClick={() => setMenuOpen(false)}
            >
              {item.label}
            </a>
          ))}
          <a
            href={DOCKFLOW_META.repoUrl}
            target="_blank"
            rel="noopener noreferrer"
            className="mobile-nav-drawer__link mobile-nav-drawer__link--muted"
            onClick={() => setMenuOpen(false)}
          >
            GitHub · v{DOCKFLOW_META.version}
          </a>
        </nav>
      )}
    </header>
  );
}
