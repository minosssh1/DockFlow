import Foundation
import SwiftUI
import Combine

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = ""
    case english = "en"
    case russian = "ru"
    case simplifiedChinese = "zh-Hans"
    case ukrainian = "uk"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:
            switch LocalizationManager.effectiveLanguageCode() {
            case "ru": return "🌐 Системный"
            case "uk": return "🌐 Системна"
            case "zh-Hans": return "🌐 跟随系统"
            default: return "🌐 System"
            }
        case .english: return "🇺🇸 English"
        case .russian: return "🇷🇺 Русский"
        case .simplifiedChinese: return "🇨🇳 简体中文"
        case .ukrainian: return "🇺🇦 Українська"
        }
    }
}

class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    @Published var currentLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(currentLanguage.rawValue, forKey: "appLanguage")
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        self.currentLanguage = AppLanguage(rawValue: saved) ?? .system
    }

    func reloadPreference() {
        let saved = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        let target = AppLanguage(rawValue: saved) ?? .system
        if currentLanguage != target {
            currentLanguage = target
        }
    }

    static func effectiveLanguageCode() -> String {
        let saved = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        if !saved.isEmpty {
            return saved
        }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        if preferred.hasPrefix("uk") {
            return "uk"
        } else if preferred.hasPrefix("ru") {
            return "ru"
        } else if preferred.hasPrefix("zh") {
            return "zh-Hans"
        } else {
            return "en"
        }
    }

    var activeLanguageCode: String {
        if currentLanguage == .system {
            return Self.effectiveLanguageCode()
        }
        return currentLanguage.rawValue
    }

    func text(ru: String, en: String, zh: String, uk: String) -> String {
        switch activeLanguageCode {
        case "en": return en
        case "zh-Hans": return zh
        case "uk": return uk
        default: return ru
        }
    }
}

enum L10n {
    private static var lm: LocalizationManager { LocalizationManager.shared }

    // Section 1
    static var genieTitle: String {
        lm.text(
            ru: "Эффект Джинна в Доке",
            en: "Genie Effect in Dock",
            zh: "Dock 神奇效果",
            uk: "Ефект Джина в Доку"
        )
    }

    static var genieSubtitle: String {
        lm.text(
            ru: "Клик по иконке активного приложения в Доке плавно сворачивает его с анимацией",
            en: "Clicking the active app icon in Dock smoothly minimizes it with animation",
            zh: "点击 Dock 中活动应用的图标以动画平滑最小化窗口",
            uk: "Клік по іконці активної програми в Доку плавно згортає її з анімацією"
        )
    }

    static var hapticTitle: String {
        lm.text(
            ru: "Тактильный отклик (Haptic)",
            en: "Haptic Feedback",
            zh: "触觉反馈 (Haptic)",
            uk: "Тактильний відгук (Haptic)"
        )
    }

    static var hapticSubtitle: String {
        lm.text(
            ru: "Виброотклик трекпада Force Touch при сворачивании и закрытии окон",
            en: "Force Touch trackpad vibration when minimizing or closing windows",
            zh: "最小化或关闭窗口时 Force Touch 触控板震动反馈",
            uk: "Вібровідгук трекпада Force Touch при згортанні та закритті вікон"
        )
    }

    static var autoClipboardTitle: String {
        lm.text(
            ru: "Автобуфер скриншотов и видео",
            en: "Auto-Copy Screenshots & Videos",
            zh: "自动复制截屏与录屏",
            uk: "Автобуфер скріншотів і відео"
        )
    }

    static var autoClipboardSubtitle: String {
        lm.text(
            ru: "Копирует новые скриншоты и записи экрана в буфер обмена (⌘V)",
            en: "Copies new screenshots and screen recordings to clipboard (⌘V)",
            zh: "自动将新截屏和录屏复制到剪贴板 (⌘V)",
            uk: "Копіює нові скріншоти та записи екрана в буфер обміну (⌘V)"
        )
    }

    static var middleClickTitle: String {
        lm.text(
            ru: "Клик колёсиком по Доку",
            en: "Middle-Click on Dock",
            zh: "Dock 图标中键点击",
            uk: "Клік коліщатком по Доку"
        )
    }

    static var quitOnCloseTitle: String {
        lm.text(
            ru: "Полное закрытие по крестику (⌘Q)",
            en: "Quit on Close Button (⌘Q)",
            zh: "点击红叉彻底退出 (⌘Q)",
            uk: "Повне закриття по хрестику (⌘Q)"
        )
    }

    static var quitOnCloseSubtitle: String {
        lm.text(
            ru: "Завершает приложение, когда закрывается его последнее окно. Вкладки сохраняются!",
            en: "Quits the app when its last window is closed. Tabs and sessions are preserved!",
            zh: "关闭最后一个窗口时彻底退出应用。标签页和会话完好保留！",
            uk: "Завершує програму при закритті її останнього вікна. Вкладки зберігаються!"
        )
    }

    // Section 2: System Settings
    static var launchAtLoginTitle: String {
        lm.text(
            ru: "Запуск при входе в систему",
            en: "Launch at Login",
            zh: "开机自启动",
            uk: "Запуск під час входу в систему"
        )
    }

    static var showPanelOnLaunchTitle: String {
        lm.text(
            ru: "Показывать окно при старте",
            en: "Show Panel on Launch",
            zh: "启动时显示设置窗口",
            uk: "Показувати вікно під час старту"
        )
    }

    static var languageTitle: String {
        lm.text(
            ru: "Язык интерфейса",
            en: "Interface Language",
            zh: "界面语言",
            uk: "Мова інтерфейсу"
        )
    }

    // Footer
    static var close: String {
        lm.text(
            ru: "Закрыть",
            en: "Close",
            zh: "关闭",
            uk: "Закрити"
        )
    }

    static var quitApp: String {
        lm.text(
            ru: "Завершить",
            en: "Quit",
            zh: "退出程序",
            uk: "Завершити"
        )
    }

    // Exclusions Sheet
    static var exclusionsHeaderSubtitle: String {
        lm.text(
            ru: "Эти приложения не завершаются (⌘Q) при закрытии окна и продолжают работать в фоне",
            en: "These apps will not quit (⌘Q) when their window is closed and will stay in background",
            zh: "关闭窗口时这些应用不会退出 (⌘Q)，而是继续在后台运行",
            uk: "Ці програми не завершуються (⌘Q) при закритті вікна та продовжують працювати у фоні"
        )
    }

    static var exclusionsEmptyTitle: String {
        lm.text(
            ru: "Список исключений пуст",
            en: "Exclusions list is empty",
            zh: "排除列表为空",
            uk: "Список винятків порожній"
        )
    }

    static var exclusionsEmptySubtitle: String {
        lm.text(
            ru: "Все приложения будут завершаться по крестику",
            en: "All applications will quit when close button is clicked",
            zh: "所有应用在点击红叉时都将退出",
            uk: "Всі програми будуть завершуватися по хрестику"
        )
    }

    static var quickAdd: String {
        lm.text(
            ru: "Быстрое добавление:",
            en: "Quick Add:",
            zh: "快速添加：",
            uk: "Швидке додавання:"
        )
    }

    static var addApplication: String {
        lm.text(
            ru: "Добавить приложение...",
            en: "Add Application...",
            zh: "添加应用程序...",
            uk: "Додати програму..."
        )
    }

    static var deleteHelp: String {
        lm.text(
            ru: "Удалить из исключений",
            en: "Remove from exclusions",
            zh: "从排除列表中移除",
            uk: "Видалити з винятків"
        )
    }

    static var musicPreset: String {
        lm.text(
            ru: "Музыка",
            en: "Music",
            zh: "音乐",
            uk: "Музика"
        )
    }

    // Menu Bar Menu
    static var settings: String {
        lm.text(
            ru: "Настройки...",
            en: "Settings...",
            zh: "设置...",
            uk: "Налаштування..."
        )
    }

    static var quitOnCloseMenu: String {
        lm.text(
            ru: "Закрывать по крестику (⌘Q)",
            en: "Quit on close (⌘Q)",
            zh: "红叉退出 (⌘Q)",
            uk: "Закривати по хрестику (⌘Q)"
        )
    }

    static var checkPermissions: String {
        lm.text(
            ru: "Проверить разрешения",
            en: "Check Permissions",
            zh: "检查权限",
            uk: "Перевірити дозволи"
        )
    }

    static var viewLogs: String {
        lm.text(
            ru: "Журнал работы",
            en: "View Logs",
            zh: "查看日志",
            uk: "Журнал роботи"
        )
    }

    static var checkForUpdates: String {
        lm.text(
            ru: "Проверить обновления...",
            en: "Check for Updates...",
            zh: "检查更新...",
            uk: "Перевірити оновлення..."
        )
    }

    static var quit: String {
        lm.text(
            ru: "Завершить DockFlow (⌘Q)",
            en: "Quit DockFlow (⌘Q)",
            zh: "退出 DockFlow (⌘Q)",
            uk: "Завершити DockFlow (⌘Q)"
        )
    }

    static var updateAvailable: String {
        lm.text(
            ru: "Доступно обновление",
            en: "Update Available",
            zh: "有新版本可用",
            uk: "Доступне оновлення"
        )
    }

    static var updateError: String {
        lm.text(
            ru: "Ошибка проверки обновлений",
            en: "Update Check Error",
            zh: "检查更新失败",
            uk: "Помилка перевірки оновлень"
        )
    }

    static var alreadyUpToDate: String {
        lm.text(
            ru: "У вас установлена последняя версия",
            en: "You're up to date",
            zh: "已是最新版本",
            uk: "У вас встановлена остання версія"
        )
    }

    static var currentVersion: String {
        lm.text(
            ru: "Текущая версия",
            en: "Current version",
            zh: "当前版本",
            uk: "Поточна версія"
        )
    }

    // System alerts & notifications
    static var permissionRequiredTitle: String {
        lm.text(
            ru: "Требуется Универсальный доступ",
            en: "Accessibility Permission Required",
            zh: "需要辅助功能权限",
            uk: "Потрібен Універсальний доступ"
        )
    }

    static var permissionRequiredMessage: String {
        lm.text(
            ru: "DockFlow нужен доступ к Универсальному доступу для сворачивания окон через Док и полного закрытия по крестику.",
            en: "DockFlow requires accessibility permission to monitor and operate windows of applications.",
            zh: "DockFlow 需要辅助功能权限以监控和操作应用程序窗口。",
            uk: "DockFlow потрібен доступ до Універсального доступу для згортання вікон через Док та повного закриття по хрестику."
        )
    }

    static var openSystemSettings: String {
        lm.text(
            ru: "Открыть Системные настройки",
            en: "Open System Settings",
            zh: "打开系统设置",
            uk: "Відкрити Системні параметри"
        )
    }

    static var later: String {
        lm.text(
            ru: "Позже",
            en: "Later",
            zh: "稍后",
            uk: "Пізніше"
        )
    }

    static var permissionGrantedTitle: String {
        lm.text(
            ru: "Доступ предоставлен",
            en: "Permission Granted",
            zh: "权限已获得",
            uk: "Доступ надано"
        )
    }

    static var permissionGrantedMessage: String {
        lm.text(
            ru: "DockFlow получил разрешение Универсального доступа и полностью готов к работе.",
            en: "DockFlow has been granted accessibility permission and is fully operational.",
            zh: "DockFlow 已获得辅助功能权限，所有功能正常可用。",
            uk: "DockFlow отримав дозвіл Універсального доступу і повністю готовий до роботи."
        )
    }

    static var permissionGrantedNotificationTitle: String {
        lm.text(
            ru: "Доступ предоставлен",
            en: "Permission Granted",
            zh: "权限已授权",
            uk: "Доступ надано"
        )
    }

    static var permissionGrantedNotificationBody: String {
        lm.text(
            ru: "Разрешение получено, все функции DockFlow активны.",
            en: "Accessibility permission granted, DockFlow is now active.",
            zh: "已获得辅助功能权限，DockFlow 已启用。",
            uk: "Дозвіл отримано, всі функції DockFlow активні."
        )
    }

    static var permissionRevoked: String {
        lm.text(
            ru: "Доступ отозван",
            en: "Permission Revoked",
            zh: "权限被撤销",
            uk: "Доступ відкликано"
        )
    }

    static var permissionRevokedMessage: String {
        lm.text(
            ru: "Разрешение Универсального доступа отозвано в настройках.",
            en: "Accessibility permission was revoked in system settings.",
            zh: "系统设置中辅助功能权限已被撤销。",
            uk: "Дозвіл Універсального доступу відкликано в налаштуваннях."
        )
    }

    static var ok: String {
        lm.text(
            ru: "ОК",
            en: "OK",
            zh: "确定",
            uk: "ОК"
        )
    }

    // Additional Settings Controls
    static var loggingTitle: String {
        lm.text(
            ru: "Диагностический журнал",
            en: "Diagnostic Logging",
            zh: "诊断日志",
            uk: "Діагностичний журнал"
        )
    }

    static var updatePolicyTitle: String {
        lm.text(
            ru: "Проверка обновлений",
            en: "Update Check",
            zh: "更新检查",
            uk: "Перевірка оновлень"
        )
    }

    static var updatePolicyOnStartup: String {
        lm.text(
            ru: "При запуске",
            en: "On Startup",
            zh: "启动时",
            uk: "Під час запуску"
        )
    }

    static var updatePolicyDaily: String {
        lm.text(
            ru: "Ежедневно",
            en: "Daily",
            zh: "每天",
            uk: "Щодня"
        )
    }

    static var updatePolicyWeekly: String {
        lm.text(
            ru: "Еженедельно",
            en: "Weekly",
            zh: "每周",
            uk: "Щотижня"
        )
    }

    static var updatePolicyDisabled: String {
        lm.text(
            ru: "Отключено",
            en: "Disabled",
            zh: "已禁用",
            uk: "Вимкнено"
        )
    }

    // File Picker & Exclusions Window
    static var filePickerAddButton: String {
        lm.text(
            ru: "Добавить",
            en: "Add",
            zh: "添加",
            uk: "Додати"
        )
    }

    static var filePickerMessage: String {
        lm.text(
            ru: "Выберите приложение, которое не должно завершаться по крестику",
            en: "Choose an application that should stay running when its window is closed",
            zh: "选择关闭窗口后仍保留后台运行的应用程序",
            uk: "Виберіть програму, яка не повинна завершуватися по хрестику"
        )
    }

    // OTA Update Alerts & Progress Window
    static var updateAlertTitle: String {
        lm.text(
            ru: "Доступно обновление DockFlow!",
            en: "DockFlow Update Available!",
            zh: "DockFlow 有新版本可用！",
            uk: "Доступне оновлення DockFlow!"
        )
    }

    static func updateAlertMessage(current: String, latest: String) -> String {
        switch lm.activeLanguageCode {
        case "en":
            return "Current version: \(current)\nLatest version: \(latest)\n\nWould you like to install this update now?"
        case "zh-Hans":
            return "当前版本：\(current)\n最新版本：\(latest)\n\n是否立即安装更新？"
        case "uk":
            return "Поточна версія: \(current)\nНова версія: \(latest)\n\nБажаєте встановити оновлення зараз?"
        default:
            return "Текущая версия: \(current)\nНовая версия: \(latest)\n\nХотите установить обновление сейчас?"
        }
    }

    static var updateNow: String {
        lm.text(
            ru: "Обновить сейчас",
            en: "Update Now",
            zh: "立即更新",
            uk: "Оновити зараз"
        )
    }

    static var updateWindowTitle: String {
        lm.text(
            ru: "Обновление DockFlow",
            en: "Updating DockFlow",
            zh: "正在更新 DockFlow",
            uk: "Оновлення DockFlow"
        )
    }

    static func updateWindowHeader(version: String) -> String {
        switch lm.activeLanguageCode {
        case "en":
            return "Updating DockFlow \(version)"
        case "zh-Hans":
            return "正在更新 DockFlow \(version)"
        case "uk":
            return "Оновлення DockFlow \(version)"
        default:
            return "Обновление DockFlow \(version)"
        }
    }

    static var updateStagePreparing: String {
        lm.text(
            ru: "Подготовка...",
            en: "Preparing...",
            zh: "准备中...",
            uk: "Підготовка..."
        )
    }

    static var updateStageInit: String {
        lm.text(
            ru: "Инициализация соединения...",
            en: "Initializing connection...",
            zh: "正在初始化连接...",
            uk: "Ініціалізація з'єднання..."
        )
    }

    static var updateStageConnecting: String {
        lm.text(
            ru: "Этап 1 из 3: Подключение к GitHub...",
            en: "Step 1 of 3: Connecting to GitHub...",
            zh: "第 1 步（共 3 步）：正在连接 GitHub...",
            uk: "Крок 1 з 3: Підключення до GitHub..."
        )
    }

    static var updateStageSecureConnection: String {
        lm.text(
            ru: "Установка безопасного соединения...",
            en: "Establishing secure connection...",
            zh: "正在建立安全连接...",
            uk: "Встановлення захищеного з'єднання..."
        )
    }

    static var updateStageDownloading: String {
        lm.text(
            ru: "Этап 1 из 3: Скачивание обновления...",
            en: "Step 1 of 3: Downloading update...",
            zh: "第 1 步（共 3 步）：正在下载更新...",
            uk: "Крок 1 з 3: Завантаження оновлення..."
        )
    }

    static func updateDownloadProgress(writtenMB: Double, totalMB: Double, percent: Int) -> String {
        switch lm.activeLanguageCode {
        case "en":
            return String(format: "Downloaded %.1f MB of %.1f MB (%d%%)", writtenMB, totalMB, percent)
        case "zh-Hans":
            return String(format: "已下载 %.1f MB / %.1f MB (%d%%)", writtenMB, totalMB, percent)
        case "uk":
            return String(format: "Завантажено %.1f МБ з %.1f МБ (%d%%)", writtenMB, totalMB, percent)
        default:
            return String(format: "Загружено %.1f МБ из %.1f МБ (%d%%)", writtenMB, totalMB, percent)
        }
    }

    static func updateDownloadProgressUnknown(writtenMB: Double) -> String {
        switch lm.activeLanguageCode {
        case "en":
            return String(format: "Downloaded %.1f MB", writtenMB)
        case "zh-Hans":
            return String(format: "已下载 %.1f MB", writtenMB)
        case "uk":
            return String(format: "Завантажено %.1f МБ", writtenMB)
        default:
            return String(format: "Загружено %.1f МБ", writtenMB)
        }
    }

    static var updateStageVerifying: String {
        lm.text(
            ru: "Этап 2 из 3: Проверка SHA-256 и установка...",
            en: "Step 2 of 3: Verifying SHA-256 & installing...",
            zh: "第 2 步（共 3 步）：正在校验 SHA-256 并安装...",
            uk: "Крок 2 з 3: Перевірка SHA-256 та встановлення..."
        )
    }

    static var updateStageInstallingDetail: String {
        lm.text(
            ru: "Проверка целостности и подписи образа...",
            en: "Verifying integrity and code signature...",
            zh: "正在校验镜像完整性与签名...",
            uk: "Перевірка цілісності та підпису образу..."
        )
    }

    static var updateStageRestarting: String {
        lm.text(
            ru: "Этап 3 из 3: Перезапуск...",
            en: "Step 3 of 3: Restarting...",
            zh: "第 3 步（共 3 步）：正在重启...",
            uk: "Крок 3 з 3: Перезапуск..."
        )
    }

    static var updateStageRestartingDetail: String {
        lm.text(
            ru: "Запуск обновленной версии DockFlow...",
            en: "Launching updated DockFlow...",
            zh: "正在启动新版 DockFlow...",
            uk: "Запуск оновленої версії DockFlow..."
        )
    }

    static var updateStageFailed: String {
        lm.text(
            ru: "Ошибка загрузки обновления",
            en: "Update Download Failed",
            zh: "更新下载失败",
            uk: "Помилка завантаження оновлення"
        )
    }

    static var updateStageReconnecting: String {
        lm.text(
            ru: "Этап 1 из 3: Повторное подключение...",
            en: "Step 1 of 3: Reconnecting...",
            zh: "第 1 步（共 3 步）：正在重新连接...",
            uk: "Крок 1 з 3: Повторне підключення..."
        )
    }

    static var updateStageRetryingDetail: String {
        lm.text(
            ru: "Повторная инициализация загрузки...",
            en: "Reinitializing download...",
            zh: "正在重新初始化下载...",
            uk: "Повторна ініціалізація завантаження..."
        )
    }

    static var updateDownloadManually: String {
        lm.text(
            ru: "Скачать вручную",
            en: "Download Manually",
            zh: "手动下载",
            uk: "Завантажити вручну"
        )
    }

    static var updateRetry: String {
        lm.text(
            ru: "Повторить",
            en: "Retry",
            zh: "重试",
            uk: "Повторити"
        )
    }

    static var updateCancel: String {
        lm.text(
            ru: "Отмена",
            en: "Cancel",
            zh: "取消",
            uk: "Скасувати"
        )
    }

    static var updateNotificationBody: String {
        lm.text(
            ru: "Нажмите «Проверить обновления...» в менюбаре, чтобы установить новую версию.",
            en: "Click \"Check for Updates...\" in the menu bar to install the new version.",
            zh: "点击菜单栏中的“检查更新...”以安装新版本。",
            uk: "Натисніть «Перевірити оновлення...» в менюбарі, щоб встановити нову версію."
        )
    }

    static var updateChecksumMissingError: String {
        lm.text(
            ru: "В релизе отсутствует файл .sha256 для проверки целостности. Используйте ручную загрузку.",
            en: "Release does not contain a .sha256 verification file. Please download manually.",
            zh: "该版本缺少 .sha256 校验文件，请手动下载更新。",
            uk: "У релізі відсутній файл .sha256 для перевірки цілісності. Скористайтеся ручним завантаженням."
        )
    }

    static var updateChecksumMismatchError: String {
        lm.text(
            ru: "Контрольная сумма SHA-256 загруженного образа не совпадает! Обновление отменено.",
            en: "Downloaded DMG SHA-256 checksum mismatch! Update aborted for safety.",
            zh: "下载的 DMG 校验和不匹配，出于安全考虑已取消更新！",
            uk: "Контрольна сума SHA-256 завантаженого образу не збігається! Оновлення скасовано."
        )
    }

    // V2.1 Popover UI
    static var tabRules: String {
        lm.text(ru: "Правила", en: "Rules", zh: "规则", uk: "Правила")
    }

    static var tabExclusions: String {
        lm.text(ru: "Исключения", en: "Exclusions", zh: "排除", uk: "Винятки")
    }

    static var tabSystem: String {
        lm.text(ru: "Система", en: "System", zh: "系统", uk: "Система")
    }

    static var axActiveShort: String {
        lm.text(ru: "AX активен", en: "AX Active", zh: "AX 已启用", uk: "AX активний")
    }

    static var axMissingShort: String {
        lm.text(ru: "Нет прав AX", en: "AX Missing", zh: "缺少 AX 权限", uk: "Немає прав AX")
    }

    static var middleClickNewWindowShort: String {
        lm.text(ru: "Новое окно", en: "New Win", zh: "新窗口", uk: "Нове вікно")
    }

    static var middleClickQuitShort: String {
        lm.text(ru: "Закрыть", en: "Quit", zh: "退出", uk: "Закрити")
    }

    static var middleClickHideShort: String {
        lm.text(ru: "Скрыть", en: "Hide", zh: "隐藏", uk: "Сховати")
    }

    static var middleClickOffShort: String {
        lm.text(ru: "Выкл", en: "Off", zh: "关闭", uk: "Вимк")
    }

    static var openLogsFolder: String {
        lm.text(ru: "Папка логов", en: "Open Logs", zh: "打开日志", uk: "Папка логів")
    }

    static var checkNow: String {
        lm.text(ru: "Проверить", en: "Check", zh: "检查", uk: "Перевірити")
    }

    static var checkingNow: String {
        lm.text(ru: "Проверка...", en: "Checking...", zh: "检查中...", uk: "Перевірка...")
    }

    static func otaReadyTitle(version: String) -> String {
        lm.text(
            ru: "Версия v\(version) готова",
            en: "Version \(version) Ready",
            zh: "版本 v\(version) 已就绪",
            uk: "Версія v\(version) готова"
        )
    }

    static func otaUpToDateTitle(version: String) -> String {
        lm.text(
            ru: "Версия v\(version) актуальна",
            en: "Version \(version) is up to date",
            zh: "v\(version) 已是最新版",
            uk: "Версія v\(version) актуальна"
        )
    }

    // Pause / Snooze
    static var pauseShort: String {
        lm.text(ru: "Пауза", en: "Pause", zh: "暂停", uk: "Пауза")
    }

    static var resumeShort: String {
        lm.text(ru: "Продолжить", en: "Resume", zh: "恢复", uk: "Продовжити")
    }

    static var pauseMenuTitle: String {
        lm.text(ru: "Пауза", en: "Pause DockFlow", zh: "暂停 DockFlow", uk: "Пауза")
    }

    static var resumeMenuTitle: String {
        lm.text(ru: "Продолжить работу", en: "Resume DockFlow", zh: "恢复运行", uk: "Продовжити роботу")
    }

    static var pause15Min: String {
        lm.text(ru: "На 15 минут", en: "For 15 minutes", zh: "暂停 15 分钟", uk: "На 15 хвилин")
    }

    static var pause30Min: String {
        lm.text(ru: "На 30 минут", en: "For 30 minutes", zh: "暂停 30 分钟", uk: "На 30 хвилин")
    }

    static var pause1Hour: String {
        lm.text(ru: "На 1 час", en: "For 1 hour", zh: "暂停 1 小时", uk: "На 1 годину")
    }

    static var pause2Hours: String {
        lm.text(ru: "На 2 часа", en: "For 2 hours", zh: "暂停 2 小时", uk: "На 2 години")
    }

    static var pauseIndefinite: String {
        lm.text(ru: "До включения", en: "Until resumed", zh: "直到手动恢复", uk: "До увімкнення")
    }

    static var pausedBannerTitle: String {
        lm.text(ru: "DockFlow на паузе", en: "DockFlow is paused", zh: "DockFlow 已暂停", uk: "DockFlow на паузі")
    }

    static func pausedUntilSubtitle(clock: String, minutes: Int) -> String {
        lm.text(
            ru: "До \(clock) · осталось \(minutes) мин",
            en: "Until \(clock) · \(minutes) min left",
            zh: "至 \(clock) · 剩余 \(minutes) 分钟",
            uk: "До \(clock) · залишилось \(minutes) хв"
        )
    }

    static var pausedIndefiniteSubtitle: String {
        lm.text(
            ru: "Отключено до ручного включения",
            en: "Paused until manually resumed",
            zh: "已暂停，直到手动恢复",
            uk: "Вимкнено до ручного увімкнення"
        )
    }

    static func pausedTooltip(clock: String?) -> String {
        if let clock {
            return lm.text(
                ru: "DockFlow (на паузе до \(clock))",
                en: "DockFlow (paused until \(clock))",
                zh: "DockFlow（暂停至 \(clock)）",
                uk: "DockFlow (на паузі до \(clock))"
            )
        }
        return lm.text(
            ru: "DockFlow (на паузе)",
            en: "DockFlow (paused)",
            zh: "DockFlow（已暂停）",
            uk: "DockFlow (на паузі)"
        )
    }

    static func pausedMenuStatus(clock: String?) -> String {
        if let clock {
            return lm.text(
                ru: "На паузе до \(clock)",
                en: "Paused until \(clock)",
                zh: "暂停至 \(clock)",
                uk: "На паузі до \(clock)"
            )
        }
        return lm.text(
            ru: "На паузе (до включения)",
            en: "Paused (until resumed)",
            zh: "已暂停（手动恢复）",
            uk: "На паузі (до увімкнення)"
        )
    }

    static var pauseCardTitle: String {
        lm.text(
            ru: "Пауза работы",
            en: "Pause DockFlow",
            zh: "暂停运行",
            uk: "Пауза роботи"
        )
    }

    static var pauseCardSubtitle: String {
        lm.text(
            ru: "Временно отключить функции с автовозвратом",
            en: "Temporarily pause all features with auto-resume",
            zh: "临时暂停所有功能并在到期后自动恢复",
            uk: "Тимчасово вимкнути функції з автоповерненням"
        )
    }

    static var updateLocationNotWritableError: String {
        lm.text(
            ru: "Нет прав на запись в папку установки приложения. Переместите DockFlow в /Applications или обновите вручную.",
            en: "Application folder is not writable. Move DockFlow to /Applications or download the update manually.",
            zh: "应用所在目录不可写，请将 DockFlow 移至 /Applications 或手动下载更新。",
            uk: "Немає прав на запис у папку встановлення програми. Перемістіть DockFlow у /Applications або оновіть вручну."
        )
    }

    static var permissionStaleTitle: String {
        lm.text(
            ru: "Нужно обновить разрешение Универсального доступа",
            en: "Accessibility Permission Needs Refresh",
            zh: "需要刷新辅助功能权限",
            uk: "Потрібно оновити дозвіл Універсального доступу"
        )
    }

    static var permissionStaleMessage: String {
        lm.text(
            ru: "После обновления macOS могла сбросить разрешение. Если DockFlow уже включён в списке, нажмите «Сбросить и запросить заново» или удалите его кнопкой «–» и добавьте снова.",
            en: "After updating, macOS may have reset this permission. If DockFlow is already turned on in the list, click “Reset and Request Again”, or remove it with “–” and add it back.",
            zh: "更新后 macOS 可能已重置此权限。如果列表中 DockFlow 已处于开启状态，请点击“重置并重新请求”，或使用“–”移除后重新添加。",
            uk: "Після оновлення macOS могла скинути цей дозвіл. Якщо DockFlow уже ввімкнено у списку, натисніть «Скинути й запросити знову» або видаліть його кнопкою «–» і додайте знову."
        )
    }

    static var resetAndRequestPermission: String {
        lm.text(
            ru: "Сбросить и запросить заново",
            en: "Reset and Request Again",
            zh: "重置并重新请求",
            uk: "Скинути й запросити знову"
        )
    }

    static var permissionResetFailedTitle: String {
        lm.text(
            ru: "Не удалось сбросить разрешение автоматически",
            en: "Could Not Reset Permission Automatically",
            zh: "无法自动重置权限",
            uk: "Не вдалося скинути дозвіл автоматично"
        )
    }

    static var permissionResetFailedMessage: String {
        lm.text(
            ru: "Откройте «Системные настройки → Конфиденциальность → Универсальный доступ», удалите DockFlow кнопкой «–» и добавьте его снова.",
            en: "Open System Settings → Privacy & Security → Accessibility, remove DockFlow using “–”, and add it back manually.",
            zh: "请打开“系统设置 → 隐私与安全性 → 辅助功能”，使用“–”移除 DockFlow 后手动重新添加。",
            uk: "Відкрийте «Системні параметри → Приватність → Універсальний доступ», видаліть DockFlow кнопкою «–» і додайте його знову."
        )
    }

    static var accessibilityMissingTooltip: String {
        lm.text(
            ru: "DockFlow — нет доступа к Универсальному доступу",
            en: "DockFlow — Accessibility permission missing",
            zh: "DockFlow — 缺少辅助功能权限",
            uk: "DockFlow — немає доступу до Універсального доступу"
        )
    }

    static var fixAccessibilityMenuItem: String {
        lm.text(
            ru: "⚠️ Исправить доступ Универсального доступа…",
            en: "⚠️ Fix Accessibility Permission…",
            zh: "⚠️ 修复辅助功能权限…",
            uk: "⚠️ Виправити дозвіл Універсального доступу…"
        )
    }

    static var updateSignatureUntrustedError: String {
        lm.text(
            ru: "Подпись обновления не совпадает с официальным ключом DockFlow — установка отменена.",
            en: "Update signature does not match the official DockFlow signing key — installation cancelled.",
            zh: "更新签名与官方 DockFlow 签名密钥不匹配 — 已取消安装。",
            uk: "Підпис оновлення не збігається з офіційним ключем DockFlow — встановлення скасовано."
        )
    }

    static var updateDowngradeRejectedError: String {
        lm.text(
            ru: "Обнаружена попытка отката на более старую или такую же версию — установка отменена.",
            en: "Update bundle version is not newer than the installed version — installation cancelled.",
            zh: "检测到降级或同版本更新 — 已取消安装。",
            uk: "Виявлено спробу відкату на старішу або ту саму версію — встановлення скасовано."
        )
    }

    static var updateUntrustedURLError: String {
        lm.text(
            ru: "Недопустимый адрес загрузки обновления — операция отклонена.",
            en: "Untrusted update download URL — operation rejected.",
            zh: "更新下载地址不受信任 — 操作已拒绝。",
            uk: "Неприпустима адреса завантаження оновлення — операцію відхилено."
        )
    }

    static var updateIncompatibleArchError: String {
        lm.text(
            ru: "Загруженное обновление не поддерживает архитектуру этого Mac.",
            en: "The downloaded update does not support this Mac's CPU architecture.",
            zh: "下载的更新不支持此 Mac 的处理器架构。",
            uk: "Завантажене оновлення не підтримує архітектуру цього Mac."
        )
    }
}
