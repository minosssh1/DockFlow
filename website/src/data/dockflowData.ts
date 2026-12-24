export const DOCKFLOW_META = {
  name: 'DockFlow',
  version: '3.5.2',
  releaseTag: '3.5.2',
  dmgUrl:
    'https://github.com/minosssh1/DockFlow/releases/download/3.5.2/DockFlow-Installer.dmg',
  releasesUrl: 'https://github.com/minosssh1/DockFlow/releases',
  repoUrl: 'https://github.com/minosssh1/DockFlow',
  issuesUrl: 'https://github.com/minosssh1/DockFlow/issues',
  licenseUrl: 'https://github.com/minosssh1/DockFlow/blob/main/LICENSE',
  license: 'MIT License',
  requirementsShort: 'macOS 14.0+ · Apple Silicon & Intel · 0.0% CPU в фоне',
  requirementsFull: 'macOS 14.0 Sonoma или новее · Universal (arm64 + x86_64)',
  idleCpu: '0.0% CPU',
  dmgName: 'DockFlow-Installer.dmg',
} as const;

export type SmartCloseScenarioId = 'standard' | 'excluded';

export interface SmartCloseScenario {
  id: SmartCloseScenarioId;
  badge: string;
  appName: string;
  bundleId: string;
  actionLabel: string;
  resultTitle: string;
  resultDetail: string;
  dockDotStaysOn: boolean;
  tabsPreserved: boolean;
}

export const SMART_CLOSE_SCENARIOS: SmartCloseScenario[] = [
  {
    id: 'standard',
    badge: 'Обычное приложение',
    appName: 'Safari',
    bundleId: 'com.apple.Safari',
    actionLabel: 'Закрыть последнее окно',
    resultTitle: 'Процесс полностью завершается (⌘Q)',
    resultDetail:
      'Индикатор под иконкой гаснет, память освобождается, а открытые вкладки корректно сохраняются до следующего запуска.',
    dockDotStaysOn: false,
    tabsPreserved: true,
  },
  {
    id: 'excluded',
    badge: 'В списке исключений',
    appName: 'Telegram',
    bundleId: 'ru.keepcoder.Telegram',
    actionLabel: 'Закрыть окно',
    resultTitle: 'Приложение остаётся работать в фоне',
    resultDetail:
      'Окно уходит с рабочего стола, но индикатор в Dock продолжает гореть — звонки, сообщения и уведомления приходят без перерывов.',
    dockDotStaysOn: true,
    tabsPreserved: false,
  },
];

export type InterfaceTabId = 'rules' | 'exclusions' | 'system';

export interface InterfaceTabSpec {
  id: InterfaceTabId;
  label: string;
  screenshot: string;
  aspectRatio: number;
  displayHeight: number;
  summary: string;
  highlights: { label: string; detail: string }[];
}

export const INTERFACE_TABS: InterfaceTabSpec[] = [
  {
    id: 'rules',
    label: 'Правила',
    screenshot: '/assets/tab_rules_ru.png',
    aspectRatio: 1,
    displayHeight: 492,
    summary:
      'Ключевые правила поведения окон и Dock включаются в один клик прямо из строки меню.',
    highlights: [
      {
        label: 'Эффект Джинна в Доке',
        detail: 'Повторный клик по активной иконке плавно сворачивает и разворачивает окно.',
      },
      {
        label: 'Полное закрытие (⌘Q)',
        detail: 'Завершает программу при закрытии последнего окна с сохранением сессий и вкладок.',
      },
      {
        label: 'Force Touch и клик колёсиком',
        detail: 'Тактильный отклик трекпада и выбор действия для средней кнопки мыши.',
      },
    ],
  },
  {
    id: 'exclusions',
    label: 'Исключения (4)',
    screenshot: '/assets/tab_exclusions_ru.png',
    aspectRatio: 1,
    displayHeight: 534,
    summary:
      'Мессенджеры и плееры не завершаются при закрытии окна — добавляйте их в один клик или с диска.',
    highlights: [
      {
        label: 'Быстрое добавление',
        detail: 'Telegram, Discord, Spotify и Музыка доступны пресетами внизу панели.',
      },
      {
        label: 'Любые программы macOS',
        detail: 'Выбор произвольного .app из папки «Программы» с привязкой по Bundle ID.',
      },
      {
        label: 'Мгновенное применение',
        detail: 'Изменения списка вступают в силу сразу, без перезапуска DockFlow.',
      },
    ],
  },
  {
    id: 'system',
    label: 'Система',
    screenshot: '/assets/tab_system_ru.png',
    aspectRatio: 1,
    displayHeight: 512,
    summary:
      'Автозапуск, удобные обновления в один клик, выбор языка и диагностический журнал.',
    highlights: [
      {
        label: 'Обновления в один клик',
        detail: 'DockFlow сам проверяет выход новых версий и предлагает обновиться прямо из меню.',
      },
      {
        label: '4 языка интерфейса',
        detail: 'Русский, English, 简体中文 и Українська — или автоматический выбор системы.',
      },
      {
        label: 'Диагностический журнал',
        detail: 'Опциональная запись журнала для поддержки и статус Универсального доступа (AX).',
      },
    ],
  },
];

export interface ExcludedAppItem {
  id: 'telegram' | 'discord' | 'spotify' | 'music';
  name: string;
  bundleId: string;
  accent: string;
}

export const DEFAULT_EXCLUSIONS: ExcludedAppItem[] = [
  { id: 'telegram', name: 'Telegram', bundleId: 'ru.keepcoder.Telegram', accent: '#35A8EC' },
  { id: 'discord', name: 'Discord', bundleId: 'com.hnc.Discord', accent: '#6C78F6' },
  { id: 'spotify', name: 'Spotify', bundleId: 'com.spotify.client', accent: '#28C764' },
  { id: 'music', name: 'Apple Music', bundleId: 'com.apple.Music', accent: '#F24468' },
];

export type MiddleClickActionId = 'newWindow' | 'quitApp' | 'hideApp' | 'disabled';

export interface MiddleClickAction {
  id: MiddleClickActionId;
  shortLabel: string;
  shortcut: string;
  description: string;
  dockPreview: string;
}

export const MIDDLE_CLICK_ACTIONS: MiddleClickAction[] = [
  {
    id: 'newWindow',
    shortLabel: 'Новое окно',
    shortcut: '⌘N',
    description: 'Открывает дополнительное окно приложения без переключения фокуса.',
    dockPreview: 'Открыть новое окно',
  },
  {
    id: 'quitApp',
    shortLabel: 'Закрыть',
    shortcut: '⌘Q',
    description: 'Полностью завершает приложение прямо кликом колёсика по его иконке в Dock.',
    dockPreview: 'Завершить процесс',
  },
  {
    id: 'hideApp',
    shortLabel: 'Скрыть',
    shortcut: '⌘H',
    description: 'Мгновенно скрывает все окна выбранной программы с экрана.',
    dockPreview: 'Скрыть все окна',
  },
  {
    id: 'disabled',
    shortLabel: 'Выкл',
    shortcut: '—',
    description: 'Средняя кнопка мыши не перехватывается и работает стандартно.',
    dockPreview: 'Перехват отключён',
  },
];

export type SupportedLocale = 'ru' | 'en' | 'zh-Hans' | 'uk';

export interface LocalePreview {
  code: SupportedLocale;
  label: string;
  tabRules: string;
  genieTitle: string;
  quitTitle: string;
  axActive: string;
}

export const LOCALE_PREVIEWS: LocalePreview[] = [
  {
    code: 'ru',
    label: 'Русский',
    tabRules: 'Правила',
    genieTitle: 'Эффект Джинна в Доке',
    quitTitle: 'Полное закрытие по крестику (⌘Q)',
    axActive: 'AX активен',
  },
  {
    code: 'en',
    label: 'English',
    tabRules: 'Rules',
    genieTitle: 'Genie Effect in Dock',
    quitTitle: 'Quit on Close Button (⌘Q)',
    axActive: 'AX active',
  },
  {
    code: 'zh-Hans',
    label: '简体中文',
    tabRules: '规则',
    genieTitle: '程序坞神奇效果',
    quitTitle: '关闭窗口时完全退出 (⌘Q)',
    axActive: 'AX 已启用',
  },
  {
    code: 'uk',
    label: 'Українська',
    tabRules: 'Правила',
    genieTitle: 'Ефект Джина в Доці',
    quitTitle: 'Повне закриття по хрестику (⌘Q)',
    axActive: 'AX активний',
  },
];

export const INSTALL_STEPS = [
  {
    num: '01',
    title: 'Скачайте DockFlow-Installer.dmg',
    text: 'Актуальный универсальный образ для Apple Silicon и Intel из GitHub Releases.',
  },
  {
    num: '02',
    title: 'Перенесите в «Программы»',
    text: 'Откройте DMG и перетащите DockFlow в папку Applications.',
  },
  {
    num: '03',
    title: 'Запустите из строки меню',
    text: 'После запуска значок DockFlow появится в верхней строке меню macOS.',
  },
  {
    num: '04',
    title: 'Разрешите Универсальный доступ',
    text: 'Системные настройки → Конфиденциальность и безопасность → Универсальный доступ.',
  },
] as const;
