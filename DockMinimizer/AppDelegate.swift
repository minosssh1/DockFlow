import Cocoa
import SwiftUI
import Combine
import UserNotifications

/// Migrates user preferences once from legacy `com.jacktony.dockminimizer` suite to `com.dockflow.app`.
private enum LegacyDefaultsMigrator {
    private static let legacySuite = "com.jacktony.dockminimizer"
    private static let markerKey = "migratedFromLegacyBundle_v1"

    private static let boolKeys: Set<String> = [
        "loggingEnabled",
        "showPanelOnLaunch",
        "quitOnCloseButton",
        "hapticFeedbackEnabled"
    ]
    private static let allowedLanguages: Set<String> = Set(AppLanguage.allCases.map(\.rawValue))
    private static let allowedMiddleClickActions: Set<String> = ["newWindow", "quitApp", "hideApp", "disabled"]
    private static let allowedUpdatePolicies: Set<String> = Set(UpdateCheckPolicy.allCases.map(\.rawValue))

    private static func isExactBool(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: markerKey) else { return }
        defer { defaults.set(true, forKey: markerKey) }

        guard let oldDefaults = UserDefaults(suiteName: legacySuite) else { return }
        let keysToMigrate = [
            "appLanguage",
            "loggingEnabled",
            "showPanelOnLaunch",
            "quitOnCloseButton",
            "hapticFeedbackEnabled",
            "middleClickAction",
            "quitOnCloseExcludedBundleIDs",
            "updateCheckPolicy",
            "lastUpdateCheckTime"
        ]

        for key in keysToMigrate {
            guard defaults.object(forKey: key) == nil, let oldValue = oldDefaults.object(forKey: key) else {
                continue
            }
            if boolKeys.contains(key) {
                if isExactBool(oldValue), let boolVal = oldValue as? Bool {
                    defaults.set(boolVal, forKey: key)
                }
            } else if key == "appLanguage" {
                if let str = oldValue as? String, allowedLanguages.contains(str) {
                    defaults.set(str, forKey: key)
                }
            } else if key == "middleClickAction" {
                if let str = oldValue as? String, allowedMiddleClickActions.contains(str) {
                    defaults.set(str, forKey: key)
                }
            } else if key == "updateCheckPolicy" {
                if let str = oldValue as? String, allowedUpdatePolicies.contains(str) {
                    defaults.set(str, forKey: key)
                }
            } else if key == "lastUpdateCheckTime" {
                if let date = oldValue as? Date {
                    defaults.set(date, forKey: key)
                }
            } else if key == "quitOnCloseExcludedBundleIDs" {
                if let list = oldValue as? [String] {
                    let sanitized = list
                        .prefix(200)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { bid in
                            !bid.isEmpty && bid.count <= 256 && bid.unicodeScalars.allSatisfy { s in
                                let v = s.value
                                return (v >= 48 && v <= 57)
                                    || (v >= 65 && v <= 90)
                                    || (v >= 97 && v <= 122)
                                    || v == 46 || v == 45 || v == 95
                            }
                        }
                    defaults.set(sanitized, forKey: key)
                }
            }
        }
    }
}

/// Borderless floating panel anchored below the Menu Bar icon, enabling custom M3 Silk Materialize motion.
private final class FloatingMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension Notification.Name {
    static let dockFlowAccessibilityPromptRequested = Notification.Name("dockFlowAccessibilityPromptRequested")
}

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    var statusItem: NSStatusItem?
    var dockMonitor: DockMonitor?
    private var isPresentingAccessibilityAlert = false
    private var isResettingAccessibility = false
    private var permissionAlertDismissed = false
    private var accessibilityHealthy = true
    private let hadPriorInstallAtLaunch: Bool
    private static let axWasEverTrustedKey = "axWasEverTrusted"
    private var floatingPanel: FloatingMenuPanel?
    private var visualEffectView: NSVisualEffectView?
    private var panelHostingView: NSHostingView<SettingsView>?
    private let panelFixedCanvasHeight: CGFloat = 620
    private var cachedTabHeights: [PopoverTab: CGFloat] = [:]
    private let panelUIState = PopoverUIState(initialTab: .rules, isPanelPresented: false)
    private var isPanelOpen = false
    private var panelCloseTask: Task<Void, Never>?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isModalSuspended = false
    private var updateWindow: NSWindow?
    private var updateDownloader: UpdateDownloader?
    private var updateVerifyTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var updateService = UpdateService.shared

    override init() {
        // Must snapshot prior-install signals BEFORE LegacyDefaultsMigrator sets migratedFromLegacyBundle_v1 = true.
        let defaults = UserDefaults.standard
        self.hadPriorInstallAtLaunch = AccessibilityHealth.detectPriorInstall(
            hasLegacyMigrationFlag: defaults.bool(forKey: "migratedFromLegacyBundle_v1"),
            hasLastUpdateCheck: defaults.object(forKey: "lastUpdateCheckTime") != nil,
            hasSavedExclusions: defaults.object(forKey: "quitOnCloseExcludedBundleIDs") != nil
        )
        LegacyDefaultsMigrator.migrateIfNeeded()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reload preferences in case singletons initialized prior to AppDelegate.init()
        LocalizationManager.shared.reloadPreference()
        LogService.shared.reloadPreference()
        HapticFeedbackService.shared.reloadPreference()
        AppExclusionManager.shared.reloadPreference()
        UpdateService.shared.reloadPreference()
        PauseManager.shared.reloadPreference()

        LogService.shared.log(category: "AppDelegate", message: "App launched: \(Bundle.main.bundlePath)")

        NSApplication.shared.setActivationPolicy(.accessory)
        UNUserNotificationCenter.current().delegate = self

        createStatusItem()
        setupPopover()

        LocalizationManager.shared.$currentLanguage
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)

        checkAccessibilityPermission()

        dockMonitor = DockMonitor.shared
        accessibilityHealthy = AXIsProcessTrusted()
        updateStatusItemAppearance()

        NotificationCenter.default.publisher(for: .dockFlowAccessibilityPromptRequested)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.presentAccessibilityAlert(force: false)
            }
            .store(in: &cancellables)

        DockMonitor.shared.$isFullyFunctional
            .removeDuplicates()
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] healthy in
                guard let self else { return }
                self.accessibilityHealthy = healthy
                if healthy && AXIsProcessTrusted() {
                    UserDefaults.standard.set(true, forKey: Self.axWasEverTrustedKey)
                    self.permissionAlertDismissed = false
                }
                self.updateStatusItemAppearance()
            }
            .store(in: &cancellables)

        AutoQuitter.shared.start()
        ScreenCaptureClipboardService.shared.start()

        let hasKey = UserDefaults.standard.object(forKey: "showPanelOnLaunch") != nil
        let showPanelOnLaunch = hasKey ? UserDefaults.standard.bool(forKey: "showPanelOnLaunch") : false
        if showPanelOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self,
                      self.accessibilityHealthy,
                      !self.isPresentingAccessibilityAlert,
                      !self.isModalSuspended else { return }
                self.openPopover()
            }
        }

        // Passive startup update check: never steals user focus with a modal dialog
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await updateService.checkForUpdates()
            if updateService.updateAvailable {
                await MainActor.run {
                    self.sendUpdateAvailableNotification()
                }
            }
        }

        updateService.$updateAvailable
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)

        PauseManager.shared.$isPaused
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)

        PauseManager.shared.$resumeDate
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in
                guard let self, !self.isModalSuspended, !self.isPointerOverStatusItemButton() else { return }
                self.closePopover()
            }
            .store(in: &cancellables)
    }

    private func checkAccessibilityPermission() {
        if AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: Self.axWasEverTrustedKey)
            accessibilityHealthy = true
        } else {
            accessibilityHealthy = false
            presentAccessibilityAlert(force: false)
        }
    }

    private func openAccessibilitySettingsWithPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Temporarily hides the `.statusBar`-level floating panel so modal `NSAlert` windows (level 8) are never occluded.
    private func withModalAlertSuspended<T>(_ body: () -> T) -> T {
        let wasSuspended = isModalSuspended
        isModalSuspended = true
        let wasVisible = floatingPanel?.isVisible == true
        if wasVisible {
            closePopover()
        }
        defer {
            isModalSuspended = wasSuspended
        }
        return body()
    }

    private func resetAndRequestAccessibilityPermission() {
        guard !isResettingAccessibility else { return }
        isResettingAccessibility = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "Accessibility", CodeSignatureVerifier.bundleIdentifier]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            let exitSemaphore = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exitSemaphore.signal() }

            var exitCode: Int32 = -1
            do {
                try process.run()
                if exitSemaphore.wait(timeout: .now() + 10) == .timedOut {
                    if process.isRunning {
                        process.terminate()
                    }
                    LogService.shared.log(level: .error, category: "AppDelegate", message: "tccutil reset timed out after 10s")
                } else {
                    exitCode = process.terminationStatus
                }
            } catch {
                LogService.shared.log(level: .error, category: "AppDelegate", message: "tccutil failed to launch: \(error.localizedDescription)")
            }
            LogService.shared.log(category: "AppDelegate", message: "tccutil reset Accessibility exited with status \(exitCode)")

            DispatchQueue.main.async {
                guard let self else { return }
                self.isResettingAccessibility = false
                if exitCode == 0 {
                    DockMonitor.shared.handlePostTCCReset()
                    self.openAccessibilitySettingsWithPrompt()
                } else {
                    guard !self.isPresentingAccessibilityAlert else { return }
                    self.isPresentingAccessibilityAlert = true
                    defer { self.isPresentingAccessibilityAlert = false }
                    self.withModalAlertSuspended {
                        NSApp.activate(ignoringOtherApps: true)
                        let errorAlert = NSAlert()
                        errorAlert.messageText = L10n.permissionResetFailedTitle
                        errorAlert.informativeText = L10n.permissionResetFailedMessage
                        errorAlert.alertStyle = .warning
                        errorAlert.addButton(withTitle: L10n.openSystemSettings)
                        _ = errorAlert.runModal()
                    }
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private func presentAccessibilityAlert(force: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !self.isPresentingAccessibilityAlert, !self.isResettingAccessibility else { return }
            if !force && self.permissionAlertDismissed { return }
            self.isPresentingAccessibilityAlert = true
            defer { self.isPresentingAccessibilityAlert = false }

            let defaults = UserDefaults.standard
            let wasEverTrusted = defaults.bool(forKey: Self.axWasEverTrustedKey) || self.hadPriorInstallAtLaunch
            let isTrusted = AXIsProcessTrusted()
            let health = AccessibilityHealth.evaluate(isTrusted: isTrusted, wasEverTrusted: wasEverTrusted)

            if health == .healthy {
                defaults.set(true, forKey: Self.axWasEverTrustedKey)
                self.permissionAlertDismissed = false
                if force && !self.accessibilityHealthy {
                    // Trusted by TCC but event tap is not running; attempt re-enable and offer recovery.
                    DockMonitor.shared.reenableTap()
                } else {
                    return
                }
            }

            self.withModalAlertSuspended {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning

                let effectiveHealth: AccessibilityHealth = (health == .healthy) ? .staleAfterUpdate : health
                switch effectiveHealth {
                case .staleAfterUpdate:
                    alert.messageText = L10n.permissionStaleTitle
                    alert.informativeText = L10n.permissionStaleMessage
                    alert.addButton(withTitle: L10n.resetAndRequestPermission)
                    alert.addButton(withTitle: L10n.openSystemSettings)
                    alert.addButton(withTitle: L10n.later)

                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn {
                        self.resetAndRequestAccessibilityPermission()
                    } else if response == .alertSecondButtonReturn {
                        self.openAccessibilitySettingsWithPrompt()
                    } else {
                        self.permissionAlertDismissed = true
                    }
                case .missing:
                    alert.messageText = L10n.permissionRequiredTitle
                    alert.informativeText = L10n.permissionRequiredMessage
                    alert.addButton(withTitle: L10n.openSystemSettings)
                    alert.addButton(withTitle: L10n.later)

                    if alert.runModal() == .alertFirstButtonReturn {
                        self.openAccessibilitySettingsWithPrompt()
                    } else {
                        self.permissionAlertDismissed = true
                    }
                case .healthy:
                    break
                }
            }
        }
    }

    private func sendUpdateAvailableNotification() {
        let latest = updateService.latestVersion ?? ""
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(L10n.updateAlertTitle) (\(latest))"
            content.body = L10n.updateNotificationBody
            content.sound = .default
            content.userInfo = ["action": "openUpdateAlert"]
            let request = UNNotificationRequest(identifier: "dockflow-update-\(latest)", content: content, trigger: nil)
            center.add(request)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.content.userInfo["action"] as? String == "openUpdateAlert" {
            DispatchQueue.main.async { [weak self] in
                self?.showUpdateAvailableAlert()
            }
        }
        completionHandler()
    }

    private func createStatusItem() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        guard let item = self.statusItem, let button = item.button else { return }

        updateStatusItemAppearance()
        button.target = self
        button.action = #selector(handleStatusBarClick)
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])

        item.isVisible = true
        button.isHidden = false
    }

    private func setupPopover() {
        let rootView = SettingsView(
            initialTab: .rules,
            uiState: panelUIState,
            fixedCanvasHeight: panelFixedCanvasHeight,
            onSelectTab: { [weak self] tab in
                self?.switchPanelTab(tab)
            },
            onContentChanged: { [weak self] in
                self?.refreshCurrentTabHeight(animated: true)
            },
            onPickExcludedApp: { [weak self] in
                self?.pickExcludedAppSafely()
            },
            onCheckForUpdates: { [weak self] in
                self?.checkUpdatesInline()
            },
            onInstallUpdate: { [weak self] in
                self?.closePopover()
                self?.performAutoUpdate()
            },
            onOpenLogs: { [weak self] in
                self?.closePopover()
                self?.openLogFolder()
            },
            onOpenAccessibilitySettings: { [weak self] in
                self?.closePopover()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.safeAreaRegions = []
        hosting.translatesAutoresizingMaskIntoConstraints = true
        // Keep hostingView pinned to the top edge with fixed 540pt height so NSWindow resize never triggers mid-animation SwiftUI relayout jumps.
        hosting.autoresizingMask = [.width, .minYMargin]
        self.panelHostingView = hosting

        let initialHeight = measureNaturalHeight(for: .rules)
        panelUIState.targetTotalHeight = initialHeight
        for tab in PopoverTab.allCases {
            _ = measureNaturalHeight(for: tab)
        }

        let panel = FloatingMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 446, height: initialHeight),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "DockFlow"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.setAccessibilitySubrole(.dialog)

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: panel.frame.size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .inactive
        effect.autoresizingMask = [.width, .height]
        hosting.frame = NSRect(x: 0, y: effect.bounds.height - panelFixedCanvasHeight, width: 446, height: panelFixedCanvasHeight)
        effect.addSubview(hosting)
        panel.contentView = effect

        self.visualEffectView = effect
        self.floatingPanel = panel
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let paused = PauseManager.shared.isPaused
        let symbolName: String
        if paused {
            symbolName = "pause.circle"
        } else if !accessibilityHealthy {
            symbolName = "exclamationmark.triangle"
        } else if updateService.updateAvailable {
            symbolName = "dock.arrow.down.rectangle"
        } else {
            symbolName = "dock.rectangle"
        }
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "DockFlow") {
            let configured = image.withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium)) ?? image
            configured.isTemplate = true
            button.image = configured
            button.title = ""
        } else {
            button.title = "DF"
        }
        button.alphaValue = paused ? 0.72 : 1.0
        if paused {
            button.toolTip = L10n.pausedTooltip(clock: PauseManager.shared.formattedResumeClock())
        } else if !accessibilityHealthy {
            button.toolTip = L10n.accessibilityMissingTooltip
        } else {
            button.toolTip = updateService.updateAvailable
                ? "DockFlow (\(L10n.updateAvailable))"
                : "DockFlow"
        }
    }

    @objc private func handleStatusBarClick() {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp {
            closePopover()
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func showContextMenu() {
        guard let item = statusItem, let button = item.button else { return }
        let menu = NSMenu()

        if !accessibilityHealthy {
            let fixItem = NSMenuItem(title: L10n.fixAccessibilityMenuItem, action: #selector(fixAccessibilityFromMenu), keyEquivalent: "")
            fixItem.target = self
            menu.addItem(fixItem)
            menu.addItem(NSMenuItem.separator())
        }

        let settingsItem = NSMenuItem(title: L10n.settings, action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        if PauseManager.shared.isPaused {
            let statusItemMenu = NSMenuItem(
                title: L10n.pausedMenuStatus(clock: PauseManager.shared.formattedResumeClock()),
                action: nil,
                keyEquivalent: ""
            )
            statusItemMenu.isEnabled = false
            menu.addItem(statusItemMenu)

            let resumeItem = NSMenuItem(title: L10n.resumeMenuTitle, action: #selector(resumeFromPause), keyEquivalent: "")
            resumeItem.target = self
            menu.addItem(resumeItem)
        } else {
            let pauseParent = NSMenuItem(title: L10n.pauseMenuTitle, action: nil, keyEquivalent: "")
            let pauseSubmenu = NSMenu()
            for duration in PauseDuration.allCases {
                if duration == .indefinite {
                    pauseSubmenu.addItem(NSMenuItem.separator())
                }
                let item = NSMenuItem(title: duration.displayName, action: #selector(pauseFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = duration.rawValue
                pauseSubmenu.addItem(item)
            }
            pauseParent.submenu = pauseSubmenu
            menu.addItem(pauseParent)
        }

        menu.addItem(NSMenuItem.separator())

        let quitOnCloseKey = "quitOnCloseButton"
        let isQuitOnClose = UserDefaults.standard.object(forKey: quitOnCloseKey) == nil || UserDefaults.standard.bool(forKey: quitOnCloseKey)
        let quitOnCloseItem = NSMenuItem(title: L10n.quitOnCloseMenu, action: #selector(toggleQuitOnClose), keyEquivalent: "")
        quitOnCloseItem.target = self
        quitOnCloseItem.state = isQuitOnClose ? .on : .off
        menu.addItem(quitOnCloseItem)

        let permissionItem = NSMenuItem(title: L10n.checkPermissions, action: #selector(checkPermissionStatus), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)

        let logItem = NSMenuItem(title: L10n.viewLogs, action: #selector(openLogFolder), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(NSMenuItem.separator())

        let updateTitle = updateService.updateAvailable
            ? "\(L10n.checkForUpdates) (\(L10n.updateAvailable))"
            : L10n.checkForUpdates
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L10n.quit, action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    private func togglePopover() {
        if isPanelOpen {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func targetPanelFrame(for height: CGFloat, verticalOffset: CGFloat = 0) -> NSRect {
        let mouseLocation = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
        let fallbackVisible = mouseScreen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let buttonWindow = statusItem?.button?.window
        let buttonVisible = buttonWindow?.occlusionState.contains(.visible) ?? false
        return FloatingPanelGeometry.computeFrame(
            panelWidth: 446,
            height: height,
            verticalOffset: verticalOffset,
            buttonFrame: buttonWindow?.frame,
            buttonVisible: buttonVisible,
            buttonScreenVisibleFrame: buttonWindow?.screen?.visibleFrame,
            fallbackScreenVisibleFrame: fallbackVisible,
            mouseLocation: mouseLocation
        )
    }

    private func measureNaturalHeight(for tab: PopoverTab) -> CGFloat {
        if let cached = cachedTabHeights[tab] {
            return cached
        }
        let measurer = NSHostingView(rootView: SettingsView(initialTab: tab, fixedCanvasHeight: nil))
        measurer.safeAreaRegions = []
        measurer.layoutSubtreeIfNeeded()
        let height = ceil(max(260, measurer.fittingSize.height))
        cachedTabHeights[tab] = height
        return height
    }

    private func switchPanelTab(_ tab: PopoverTab) {
        guard panelUIState.selectedTab != tab else { return }
        let nextHeight = measureNaturalHeight(for: tab)
        let duration: TimeInterval = 0.24

        withAnimation(.timingCurve(0.20, 1.0, 0.32, 1.0, duration: duration)) {
            panelUIState.selectedTab = tab
            panelUIState.targetTotalHeight = nextHeight
        }
        resizeFloatingPanel(to: nextHeight, animated: true, duration: duration)
    }

    private func refreshCurrentTabHeight(animated: Bool) {
        cachedTabHeights.removeAll()
        let nextHeight = measureNaturalHeight(for: panelUIState.selectedTab)
        if animated {
            withAnimation(.timingCurve(0.20, 1.0, 0.32, 1.0, duration: 0.22)) {
                panelUIState.targetTotalHeight = nextHeight
            }
        } else {
            panelUIState.targetTotalHeight = nextHeight
        }
        resizeFloatingPanel(to: nextHeight, animated: animated, duration: 0.22)
    }

    private func resizeFloatingPanel(to height: CGFloat, animated: Bool, duration: TimeInterval = 0.24) {
        guard let panel = floatingPanel, isPanelOpen else { return }
        let targetFrame = targetPanelFrame(for: height)
        guard abs(panel.frame.height - targetFrame.height) > 0.5 else { return }

        if animated {
            Task { @MainActor [weak self] in
                guard let self, let panel = self.floatingPanel else { return }
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 1.0, 0.32, 1.0)
                    panel.animator().setFrame(targetFrame, display: false)
                }
                panel.invalidateShadow()
            }
        } else {
            panel.setFrame(targetFrame, display: false)
            panel.invalidateShadow()
        }
    }

    private func openPopover() {
        guard let panel = floatingPanel, !isPanelOpen else { return }
        panelCloseTask?.cancel()
        panelCloseTask = nil
        isPanelOpen = true

        LaunchAtLoginManager.shared.refreshStatus()
        ScreenCaptureClipboardService.shared.refreshWatchedDirectoryIfNeeded()
        let targetHeight = measureNaturalHeight(for: panelUIState.selectedTab)
        panelUIState.targetTotalHeight = targetHeight
        let finalFrame = targetPanelFrame(for: targetHeight, verticalOffset: 0)
        let startFrame = targetPanelFrame(for: targetHeight, verticalOffset: 6)

        visualEffectView?.state = .active

        if !panel.isVisible {
            panelUIState.isPanelPresented = false
            panel.alphaValue = 0.0
            panel.setFrame(startFrame, display: false)
        }

        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installEventMonitors()

        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.isPanelOpen, let panel = self.floatingPanel else { return }
            withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.19)) {
                self.panelUIState.isPanelPresented = true
            }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.19
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                panel.animator().alphaValue = 1.0
                panel.animator().setFrame(finalFrame, display: true)
            }
            guard self.isPanelOpen else { return }
            panel.invalidateShadow()
        }
    }

    private func closePopover() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        removeEventMonitors()

        if let panel = floatingPanel {
            let exitFrame = targetPanelFrame(for: panel.frame.height, verticalOffset: 5)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 0.0
                panel.animator().setFrame(exitFrame, display: true)
            }
        }

        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.14)) {
            panelUIState.isPanelPresented = false
        }

        panelCloseTask?.cancel()
        panelCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, !Task.isCancelled, !self.isPanelOpen else { return }
            self.floatingPanel?.orderOut(nil)
            self.visualEffectView?.state = .inactive
        }
    }

    private func isPointerOverStatusItemButton() -> Bool {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }
        return buttonWindow.frame.contains(NSEvent.mouseLocation)
    }

    private func installEventMonitors() {
        removeEventMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !self.isModalSuspended, !self.isPointerOverStatusItemButton() else { return }
            self.closePopover()
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53, let self, self.isPanelOpen, !self.isModalSuspended {
                self.closePopover()
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func pickExcludedAppSafely() {
        isModalSuspended = true
        let wasVisible = floatingPanel?.isVisible == true
        if wasVisible {
            floatingPanel?.orderOut(nil)
        }
        AppExclusionManager.shared.addAppViaFilePicker()
        isModalSuspended = false
        if isPanelOpen {
            refreshCurrentTabHeight(animated: false)
            NSApplication.shared.activate(ignoringOtherApps: true)
            floatingPanel?.makeKeyAndOrderFront(nil)
        }
    }

    private func checkUpdatesInline() {
        Task {
            await updateService.checkForUpdates(force: true)
            await MainActor.run {
                self.updateStatusItemAppearance()
            }
        }
    }

    @objc private func pauseFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let duration = PauseDuration(rawValue: raw) else {
            return
        }
        PauseManager.shared.pause(for: duration)
    }

    @objc private func resumeFromPause() {
        PauseManager.shared.resume(manual: true)
    }

    @objc private func toggleQuitOnClose() {
        let key = "quitOnCloseButton"
        let current = UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(!current, forKey: key)
    }

    @objc private func fixAccessibilityFromMenu() {
        presentAccessibilityAlert(force: true)
    }

    @objc private func checkPermissionStatus() {
        if AXIsProcessTrusted() && DockMonitor.shared.isFullyFunctional {
            UserDefaults.standard.set(true, forKey: Self.axWasEverTrustedKey)
            withModalAlertSuspended {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = L10n.permissionGrantedTitle
                alert.informativeText = L10n.permissionGrantedMessage
                alert.alertStyle = .informational
                alert.addButton(withTitle: L10n.ok)
                alert.runModal()
            }
        } else {
            presentAccessibilityAlert(force: true)
        }
    }

    @objc private func openLogFolder() {
        LogService.shared.openLogFolder()
    }

    private func showUpdateAvailableAlert() {
        LogService.shared.log(category: "UpdateService", message: "Showing update dialog: \(updateService.latestVersion ?? "?")")
        let shouldUpdate = withModalAlertSuspended { () -> Bool in
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L10n.updateAlertTitle
            alert.informativeText = L10n.updateAlertMessage(
                current: updateService.currentVersion,
                latest: updateService.latestVersion ?? "?"
            )
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.updateNow)
            alert.addButton(withTitle: L10n.later)
            return alert.runModal() == .alertFirstButtonReturn
        }
        if shouldUpdate {
            performAutoUpdate()
        }
    }

    private func performAutoUpdate() {
        guard let downloadURL = updateService.downloadURL else {
            updateService.openReleasePage()
            return
        }
        let pinnedSHA256URL = updateService.sha256URL
        let currentInstalledVersion = updateService.currentVersion

        if let existingWin = updateWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            existingWin.makeKeyAndOrderFront(nil)
            return
        }

        let targetVersion = updateService.latestVersion ?? ""
        let viewModel = UpdateProgressViewModel()
        let hostingView = NSHostingView(rootView: UpdateProgressView(viewModel: viewModel, targetVersion: targetVersion))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = L10n.updateWindowTitle
        window.contentView = hostingView
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.updateWindow = window

        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        let downloader = UpdateDownloader()
        self.updateDownloader = downloader

        viewModel.onCancel = { [weak self, weak window] in
            self?.updateVerifyTask?.cancel()
            self?.updateVerifyTask = nil
            downloader.cancel()
            window?.close()
            self?.updateWindow = nil
            self?.updateDownloader = nil
        }

        viewModel.onManualDownload = { [weak self, weak window] in
            self?.updateVerifyTask?.cancel()
            self?.updateVerifyTask = nil
            downloader.cancel()
            window?.close()
            self?.updateWindow = nil
            self?.updateDownloader = nil
            self?.updateService.openReleasePage()
        }

        viewModel.stageTitle = L10n.updateStageConnecting
        viewModel.stageDetail = L10n.updateStageSecureConnection
        viewModel.isIndeterminate = true

        downloader.onProgress = { progress, written, total in
            viewModel.isIndeterminate = false
            viewModel.progress = progress
            viewModel.stageTitle = L10n.updateStageDownloading

            let mbWritten = Double(written) / (1024 * 1024)
            let mbTotal = Double(total) / (1024 * 1024)
            if total > 0 {
                viewModel.stageDetail = L10n.updateDownloadProgress(
                    writtenMB: mbWritten,
                    totalMB: mbTotal,
                    percent: Int(progress * 100)
                )
            } else {
                viewModel.stageDetail = L10n.updateDownloadProgressUnknown(writtenMB: mbWritten)
            }
        }

        downloader.onComplete = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let stagedDMG):
                viewModel.stageTitle = L10n.updateStageVerifying
                viewModel.stageDetail = L10n.updateStageInstallingDetail
                viewModel.progress = 1.0
                viewModel.isIndeterminate = true

                // Hand staging directory ownership to updateVerifyTask so cancel() never deletes it mid-hdiutil.
                downloader.releaseStagingDirectoryForInstall()

                self.updateVerifyTask?.cancel()
                self.updateVerifyTask = Task { [weak self] in
                    guard let self else { return }
                    let stageDir = stagedDMG.deletingLastPathComponent()
                    do {
                        try await self.updateService.verifyDMGChecksum(
                            dmgURL: stagedDMG,
                            sha256URL: pinnedSHA256URL
                        )
                        try Task.checkCancellation()

                        let verifiedAppURL = try await self.updateService.verifyDMGSignature(
                            dmgURL: stagedDMG,
                            minimumNewerThan: currentInstalledVersion
                        )
                        try Task.checkCancellation()

                        await MainActor.run {
                            guard !Task.isCancelled, self.updateWindow != nil else { return }
                            viewModel.stageTitle = L10n.updateStageRestarting
                            viewModel.stageDetail = L10n.updateStageRestartingDetail
                        }

                        try await Task.sleep(nanoseconds: 400_000_000)
                        try Task.checkCancellation()

                        try await MainActor.run {
                            guard !Task.isCancelled, self.updateWindow != nil else {
                                try? FileManager.default.removeItem(at: stageDir)
                                return
                            }
                            try self.updateService.applyUpdateAndRestart(verifiedAppURL: verifiedAppURL)
                            self.updateWindow?.close()
                            self.updateWindow = nil
                            self.updateDownloader = nil
                            self.updateVerifyTask = nil
                        }
                    } catch is CancellationError {
                        try? FileManager.default.removeItem(at: stageDir)
                    } catch {
                        try? FileManager.default.removeItem(at: stageDir)
                        await MainActor.run {
                            guard !Task.isCancelled else { return }
                            viewModel.isFailed = true
                            viewModel.stageTitle = L10n.updateStageFailed
                            viewModel.stageDetail = error.localizedDescription
                        }
                    }
                }

            case .failure(let error):
                viewModel.isFailed = true
                viewModel.stageTitle = L10n.updateStageFailed
                viewModel.stageDetail = error.localizedDescription
            }
        }

        viewModel.onRetry = { [weak self] in
            self?.updateVerifyTask?.cancel()
            self?.updateVerifyTask = nil
            viewModel.isFailed = false
            viewModel.stageTitle = L10n.updateStageReconnecting
            viewModel.stageDetail = L10n.updateStageRetryingDetail
            viewModel.isIndeterminate = true
            downloader.start(url: downloadURL)
        }

        downloader.start(url: downloadURL)
    }

    @objc private func checkForUpdates() {
        Task {
            await updateService.checkForUpdates(force: true)

            await MainActor.run {
                if updateService.updateAvailable {
                    self.showUpdateAvailableAlert()
                } else if let error = updateService.errorMessage {
                    let alert = NSAlert()
                    alert.messageText = L10n.updateError
                    alert.informativeText = error
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: L10n.ok)
                    alert.runModal()
                } else {
                    let alert = NSAlert()
                    alert.messageText = L10n.alreadyUpToDate
                    alert.informativeText = "\(L10n.currentVersion): \(updateService.currentVersion)"
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: L10n.ok)
                    alert.runModal()
                }
            }
        }
    }

    @objc private func openSettings() {
        openPopover()
    }

    @objc private func quitApp() {
        closePopover()
        NSApplication.shared.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        if closedWindow === updateWindow {
            updateVerifyTask?.cancel()
            updateVerifyTask = nil
            updateDownloader?.cancel()
            updateDownloader = nil
            updateWindow = nil
        }
    }
}
