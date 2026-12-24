import Cocoa
import os

/// Handles window minimization and restoration operations using Accessibility API.
final class WindowMinimizer {
    static let shared = WindowMinimizer()

    private let lastPermissionPromptLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    private init() {}

    /// Reliably activates an app on macOS 14/15 from a background `.accessory` utility, preserving window focus.
    static func activateAppReliably(_ app: NSRunningApplication, raiseWindow: AXUIElement? = nil) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXHelper.setTimeout(axApp, AXHelper.defaultTimeout)
        _ = AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if let raiseWindow {
            AXHelper.setTimeout(raiseWindow, AXHelper.defaultTimeout)
            _ = AXUIElementPerformAction(raiseWindow, kAXRaiseAction as CFString)
        }
        DispatchQueue.main.async {
            app.activate(options: [.activateAllWindows])
        }
    }

    /// Toggles minimization state of the given application.
    /// - Returns: `true` if the Dock click should be consumed, `false` if Dock should handle it natively.
    @discardableResult
    func toggleMinimization(app: NSRunningApplication) -> Bool {
        let appName = app.localizedName ?? "Unknown"
        let pid = app.processIdentifier

        guard AXIsProcessTrusted() else {
            LogService.shared.log(level: .error, category: "WindowMinimizer", message: "Accessibility permission not granted")
            showPermissionNotificationIfNeeded()
            return false
        }

        if app.isHidden {
            LogService.shared.log(category: "WindowMinimizer", message: "App is hidden, letting Dock restore: \(appName)")
            return false
        }

        let classified = WindowClassifier.classifyWindows(for: pid)
        guard !classified.isEmpty else {
            // Do not hide apps that have 0 user windows (e.g., Finder with only AXDesktop).
            LogService.shared.log(category: "WindowMinimizer", message: "No user windows for \(appName), passing click to Dock")
            return false
        }

        let visibleWindows = classified.filter { !$0.isMinimized }
        if visibleWindows.isEmpty {
            if classified.count > 1 {
                var restoredCount = 0
                // Restore in reverse order so the previously top-most window finishes on top (preserving Z-order).
                for winInfo in classified.reversed() {
                    if AXUIElementSetAttributeValue(winInfo.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                        restoredCount += 1
                    }
                }
                if restoredCount > 0 {
                    Self.activateAppReliably(app, raiseWindow: classified.first?.element)
                    LogService.shared.log(category: "WindowMinimizer", message: "Restored \(restoredCount) minimized windows for \(appName)")
                    HapticFeedbackService.shared.playTap()
                    return true
                }
            }
            // Single minimized window (or AX restore failed): pass click to Dock for native reverse Genie restore.
            LogService.shared.log(category: "WindowMinimizer", message: "All windows already minimized for \(appName), passing click to Dock")
            return false
        }

        // Only operate on windows residing on the active Space; never secretly minimize windows on other Spaces.
        let activeSpaceVisible = visibleWindows.filter { $0.isOnActiveScreenSpace }
        if activeSpaceVisible.isEmpty {
            let minimized = classified.filter { $0.isMinimized }
            if !minimized.isEmpty {
                var restoredCount = 0
                for winInfo in minimized.reversed() {
                    if AXUIElementSetAttributeValue(winInfo.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                        restoredCount += 1
                    }
                }
                if restoredCount > 0 {
                    Self.activateAppReliably(app, raiseWindow: minimized.first?.element)
                    HapticFeedbackService.shared.playTap()
                    return true
                }
            }
            LogService.shared.log(category: "WindowMinimizer", message: "Visible windows for \(appName) are on another Space; passing click to Dock")
            return false
        }

        let candidateWindows = activeSpaceVisible

        // Skip fullscreen windows cleanly instead of calling app.hide().
        let minimizableTargets = candidateWindows.filter { !$0.isFullScreen }
        if minimizableTargets.isEmpty {
            LogService.shared.log(category: "WindowMinimizer", message: "Fullscreen window active for \(appName), passing click without hiding")
            return false
        }

        var didMinimize = false
        for winInfo in minimizableTargets {
            if let btnElem = AXHelper.asElement(AXHelper.copyValue(winInfo.element, kAXMinimizeButtonAttribute as String)) {
                AXHelper.setTimeout(btnElem, AXHelper.defaultTimeout)
                if AXUIElementPerformAction(btnElem, kAXPressAction as CFString) == .success {
                    didMinimize = true
                    continue
                }
            }

            if AXUIElementSetAttributeValue(winInfo.element, kAXMinimizedAttribute as CFString, true as CFTypeRef) == .success {
                didMinimize = true
            }
        }

        if !didMinimize {
            let hasMinimizedAlready = classified.contains { $0.isMinimized }
            if !hasMinimizedAlready {
                DispatchQueue.main.async {
                    app.hide()
                }
                LogService.shared.log(category: "WindowMinimizer", message: "Hide fallback for non-minimizable window: \(appName)")
                HapticFeedbackService.shared.playTap()
                return true
            }
            return false
        }

        LogService.shared.log(category: "WindowMinimizer", message: "Minimized with Genie: \(appName)")
        HapticFeedbackService.shared.playTap()
        return true
    }

    /// Returns true only when clicking a frontmost app's Dock icon should trigger DockFlow toggle logic
    /// (i.e. has visible windows to minimize, or 2+ minimized windows to batch-restore).
    /// Returns false for a single minimized window so Dock natively unminimizes it without a 15ms re-minimize race.
    func shouldInterceptFrontmostDockClick(app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted(), !app.isHidden else { return false }
        let classified = WindowClassifier.classifyWindows(for: app.processIdentifier)
        guard !classified.isEmpty else { return false }
        let visibleCount = classified.filter { !$0.isMinimized }.count
        if visibleCount > 0 {
            return true
        }
        return classified.count > 1
    }

    /// Checks whether an app has 2+ user windows and all of them are currently minimized.
    func isAllMinimizedMultiWindow(app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted(), !app.isHidden else { return false }
        let classified = WindowClassifier.classifyWindows(for: app.processIdentifier)
        return classified.count > 1 && classified.allSatisfy({ $0.isMinimized })
    }

    /// Restores any remaining minimized windows after the Dock has natively activated the app and raised its first window.
    func restoreRemainingMinimizedWindows(for app: NSRunningApplication) {
        guard AXIsProcessTrusted(), !app.isHidden else { return }
        let minimized = WindowClassifier.classifyWindows(for: app.processIdentifier).filter { $0.isMinimized }
        guard !minimized.isEmpty else { return }

        var restoredCount = 0
        for winInfo in minimized.reversed() {
            if AXUIElementSetAttributeValue(winInfo.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                restoredCount += 1
            }
        }
        if restoredCount > 0 {
            Self.activateAppReliably(app, raiseWindow: nil)
            LogService.shared.log(category: "WindowMinimizer", message: "Restored \(restoredCount) additional minimized windows for \(app.localizedName ?? "Unknown")")
            HapticFeedbackService.shared.playTap()
        }
    }

    /// Restores all windows when a multi-window app is clicked while every user window is minimized.
    func restoreAllIfAllMinimizedMultiWindow(app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted(), !app.isHidden else { return false }

        let classified = WindowClassifier.classifyWindows(for: app.processIdentifier)
        guard classified.count > 1, classified.allSatisfy({ $0.isMinimized }) else {
            return false
        }

        var restoredCount = 0
        for winInfo in classified.reversed() {
            if AXUIElementSetAttributeValue(winInfo.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success {
                restoredCount += 1
            }
        }

        guard restoredCount > 0 else { return false }

        let appName = app.localizedName ?? "Unknown"
        Self.activateAppReliably(app, raiseWindow: classified.first?.element)
        LogService.shared.log(category: "WindowMinimizer", message: "Restored \(restoredCount) minimized windows for \(appName)")
        HapticFeedbackService.shared.playTap()
        return true
    }

    private func showPermissionNotificationIfNeeded() {
        let now = DispatchTime.now().uptimeNanoseconds
        let shouldPrompt = lastPermissionPromptLock.withLock { last -> Bool in
            if last != 0 && now &- last < 30_000_000_000 { // max once every 30s
                return false
            }
            last = now
            return true
        }
        guard shouldPrompt else { return }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .dockFlowAccessibilityPromptRequested, object: nil)
        }
    }
}
