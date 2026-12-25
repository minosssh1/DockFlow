import Cocoa
import Carbon
import UserNotifications
import os

// Global callback function for CGEventTap running on dedicated background thread
private func globalEventCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let monitor = Unmanaged<DockMonitor>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if type == .tapDisabledByTimeout {
            LogService.shared.log(level: .warning, category: "DockMonitor", message: "CGEventTap disabled by timeout; re-enabling")
        }
        monitor.reenableTap()
        return Unmanaged.passUnretained(event)
    }

    let consumed = monitor.handleEvent(proxy: proxy, type: type, event: event)
    return consumed ? nil : Unmanaged.passUnretained(event)
}

/// Monitors Dock clicks, middle-clicks, and close-button clicks using an off-main-thread CGEventTap.
final class DockMonitor: ObservableObject {
    static let shared = DockMonitor()

    private enum NewWindowMenuOutcome {
        case pressed
        case foundButDisabled
        case notFound
    }

    private enum PendingLeftGesture {
        case dockFrontmost(tile: DockTileInfo, app: NSRunningApplication, downLocation: CGPoint, downTimeNs: UInt64)
        case dockAllMinimizedMulti(tile: DockTileInfo, app: NSRunningApplication, downLocation: CGPoint, downTimeNs: UInt64)
        case browserCloseButton(pid: pid_t, app: NSRunningApplication, targetWindow: AXUIElement, knownWindowIDs: Set<CGWindowID>, downLocation: CGPoint, downTimeNs: UInt64)
        case regularCloseButton(pid: pid_t, app: NSRunningApplication, targetWindow: AXUIElement, downLocation: CGPoint, downTimeNs: UInt64)

        var downLocation: CGPoint {
            switch self {
            case .dockFrontmost(_, _, let loc, _),
                 .dockAllMinimizedMulti(_, _, let loc, _),
                 .browserCloseButton(_, _, _, _, let loc, _),
                 .regularCloseButton(_, _, _, let loc, _):
                return loc
            }
        }

        var isDockGesture: Bool {
            switch self {
            case .dockFrontmost, .dockAllMinimizedMulti: return true
            case .browserCloseButton, .regularCloseButton: return false
            }
        }
    }

    private struct TapState {
        var tapGeneration: UInt64 = 0
        var eventTap: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var tapRunLoop: CFRunLoop?
        var isStartingTap: Bool = false
        var suppressedOtherUpUntilNs: UInt64 = 0
        var pendingLeftGesture: PendingLeftGesture? = nil
        var genieMinimizeEnabled: Bool = true
        var quitOnCloseButton: Bool = true
        var middleClickAction: String = "newWindow"
        var isPaused: Bool = false
        var newWindowKeyCode: CGKeyCode = 0x2D
    }

    private let tapLock = OSAllocatedUnfairLock<TapState>(initialState: TapState())
    private var tapThread: Thread?
    private var permissionCheckTimer: Timer?
    private var lastPermissionState: Bool = false

    private let systemWideElement: AXUIElement = {
        let sys = AXUIElementCreateSystemWide()
        AXHelper.setTimeout(sys, AXHelper.tapTimeout)
        return sys
    }()

    @Published var isFullyFunctional: Bool = false

    private init() {
        refreshCachedPreferences()
        refreshNewWindowKeyCode()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(accessibilityTrustDidChange),
            name: NSNotification.Name("com.apple.accessibility.api"),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(keyboardInputSourceDidChange),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil
        )
        tapLock.withLock { $0.isPaused = PauseManager.shared.isPausedNow }
        _ = DockGeometryService.shared
        tryStartEventTap()
        startPermissionCheckTimer()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        permissionCheckTimer?.invalidate()
        stopEventTap()
    }

    @objc private func userDefaultsDidChange() {
        refreshCachedPreferences()
    }

    @objc private func keyboardInputSourceDidChange() {
        refreshNewWindowKeyCode()
    }

    private func refreshNewWindowKeyCode() {
        let resolveBlock = { [weak self] in
            guard let self else { return }
            let code = Self.virtualKeyCodeForASCIIChar("n") ?? 0x2D
            self.tapLock.withLock { $0.newWindowKeyCode = code }
        }
        if Thread.isMainThread {
            resolveBlock()
        } else {
            DispatchQueue.main.async(execute: resolveBlock)
        }
    }

    @objc private func accessibilityTrustDidChange() {
        // System delivers AX changes asynchronously after toggle; slight delay lets TCC settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.checkPermissionState()
        }
    }

    private func refreshCachedPreferences() {
        let defaults = UserDefaults.standard
        let genie = defaults.object(forKey: "genieMinimizeEnabled") == nil || defaults.bool(forKey: "genieMinimizeEnabled")
        let quitClose = defaults.object(forKey: "quitOnCloseButton") == nil || defaults.bool(forKey: "quitOnCloseButton")
        let middle = defaults.string(forKey: "middleClickAction") ?? "newWindow"
        tapLock.withLock { state in
            state.genieMinimizeEnabled = genie
            state.quitOnCloseButton = quitClose
            state.middleClickAction = middle
        }
    }

    func setPaused(_ paused: Bool) {
        tapLock.withLock { state in
            state.isPaused = paused
            state.suppressedOtherUpUntilNs = 0
            if let tap = state.eventTap {
                CGEvent.tapEnable(tap: tap, enable: !paused)
            }
        }
        if !paused {
            tryStartEventTap()
        }
    }

    func reenableTap() {
        let shouldStart = tapLock.withLock { state -> Bool in
            guard !state.isPaused else { return false }
            if let tap = state.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                return false
            }
            return !state.isStartingTap
        }
        if shouldStart && AXIsProcessTrusted() {
            tryStartEventTap()
        }
    }

    /// Forces a fresh Accessibility polling cycle after `tccutil reset Accessibility`.
    func handlePostTCCReset() {
        stopEventTap()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastPermissionState = false
            self.isFullyFunctional = false
            self.adjustTimerInterval()
        }
    }

    private func startPermissionCheckTimer() {
        let trusted = AXIsProcessTrusted()
        lastPermissionState = trusted
        adjustTimerInterval()
        checkPermissionState(isInitial: true)
    }

    private func checkPermissionState(isInitial: Bool = false) {
        let trusted = AXIsProcessTrusted()
        let hasTapOrStarting = tapLock.withLock { $0.eventTap != nil || $0.isStartingTap }

        DispatchQueue.main.async { [weak self] in
            self?.isFullyFunctional = trusted && hasTapOrStarting
        }

        if trusted != lastPermissionState || isInitial {
            if !isInitial {
                LogService.shared.log(category: "DockMonitor", message: "Accessibility trust changed: \(lastPermissionState) -> \(trusted)")
                if trusted {
                    DockGeometryService.shared.rebuildObserverIfTrusted()
                    sendNotification(title: L10n.permissionGrantedNotificationTitle, body: L10n.permissionGrantedNotificationBody)
                } else {
                    sendNotification(title: L10n.permissionRevoked, body: L10n.permissionRevokedMessage)
                }
            }
            lastPermissionState = trusted
            adjustTimerInterval()
        }

        if trusted {
            if !hasTapOrStarting {
                LogService.shared.log(category: "DockMonitor", message: "Accessibility permission granted, starting eventTap")
                tryStartEventTap()
            } else {
                reenableTap()
            }
        } else if hasTapOrStarting {
            LogService.shared.log(level: .warning, category: "DockMonitor", message: "Accessibility permission revoked, stopping eventTap")
            stopEventTap()
        }
    }

    private func sendNotification(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
    }

    private func adjustTimerInterval() {
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = nil
        let hasActiveTap = tapLock.withLock { $0.eventTap != nil || $0.isStartingTap }
        // Zero periodic background polling once Accessibility is trusted AND the event tap is active.
        guard !(lastPermissionState && hasActiveTap) else { return }

        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkPermissionState()
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionCheckTimer = timer
    }

    private func stopEventTap() {
        let previous = tapLock.withLock { state -> (CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
            state.tapGeneration &+= 1
            let out = (state.eventTap, state.runLoopSource, state.tapRunLoop)
            state.eventTap = nil
            state.runLoopSource = nil
            state.tapRunLoop = nil
            state.isStartingTap = false
            state.suppressedOtherUpUntilNs = 0
            return out
        }

        if let tap = previous.0 {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = previous.2, let src = previous.1 {
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                CFRunLoopRemoveSource(rl, src, .commonModes)
                CFRunLoopStop(rl)
            }
            CFRunLoopWakeUp(rl)
        }
        tapThread = nil

        DispatchQueue.main.async { [weak self] in
            self?.isFullyFunctional = false
        }
    }

    private func tryStartEventTap() {
        guard AXIsProcessTrusted() else { return }

        let startGen = tapLock.withLock { state -> UInt64? in
            if let tap = state.eventTap {
                if !state.isPaused && !CGEvent.tapIsEnabled(tap: tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return nil
            }
            if state.isStartingTap {
                return nil
            }
            state.isStartingTap = true
            state.tapGeneration &+= 1
            return state.tapGeneration
        }
        guard let expectedGeneration = startGen else { return }

        startEventTapThread(expectedGeneration: expectedGeneration)
    }

    private func startEventTapThread(expectedGeneration: UInt64) {
        let thread = Thread { [weak self] in
            guard let self else { return }

            let eventMask =
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue) |
                (1 << CGEventType.leftMouseUp.rawValue) |
                (1 << CGEventType.otherMouseDown.rawValue) |
                (1 << CGEventType.otherMouseUp.rawValue)

            let selfPointer = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .tailAppendEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(eventMask),
                callback: globalEventCallback,
                userInfo: selfPointer
            ) else {
                self.tapLock.withLock { state in
                    if state.tapGeneration == expectedGeneration {
                        state.isStartingTap = false
                    }
                }
                LogService.shared.log(level: .error, category: "DockMonitor", message: "Failed to create CGEventTap")
                DispatchQueue.main.async { [weak self] in
                    self?.isFullyFunctional = false
                    self?.adjustTimerInterval()
                }
                return
            }

            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            let rl = CFRunLoopGetCurrent()

            let published = self.tapLock.withLock { state -> Bool in
                guard state.tapGeneration == expectedGeneration else {
                    return false
                }
                state.eventTap = tap
                state.runLoopSource = source
                state.tapRunLoop = rl
                state.isStartingTap = false
                return true
            }
            guard published else {
                CGEvent.tapEnable(tap: tap, enable: false)
                CFMachPortInvalidate(tap)
                return
            }

            if let source {
                CFRunLoopAddSource(rl, source, .commonModes)
                let paused = self.tapLock.withLock { $0.isPaused }
                CGEvent.tapEnable(tap: tap, enable: !paused)
                DispatchQueue.main.async { [weak self] in
                    self?.isFullyFunctional = AXIsProcessTrusted()
                }
                LogService.shared.log(category: "DockMonitor", message: "CGEventTap started on dedicated runloop thread")
                CFRunLoopRun()
            }
        }
        thread.name = "com.dockflow.app.eventtap"
        thread.qualityOfService = .userInteractive
        tapThread = thread
        thread.start()
    }

    // MARK: - Event Dispatch

    func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds

        if type == .leftMouseDragged {
            let loc = event.location
            tapLock.withLock { state in
                guard let pending = state.pendingLeftGesture, pending.isDockGesture else { return }
                let down = pending.downLocation
                if hypot(loc.x - down.x, loc.y - down.y) > 6.0 {
                    // User started dragging the Dock icon -> cancel pending minimize/restore completely.
                    state.pendingLeftGesture = nil
                }
            }
            return false
        }

        if type == .leftMouseUp {
            let pending = tapLock.withLock { state -> PendingLeftGesture? in
                let g = state.pendingLeftGesture
                state.pendingLeftGesture = nil
                return g
            }
            guard let pending, !PauseManager.shared.isPausedNow else {
                return false
            }
            return autoreleasepool { handleLeftMouseUp(pending: pending, location: event.location, now: now) }
        }

        if type == .otherMouseUp {
            let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
            guard buttonNumber == 2 else { return false }
            return tapLock.withLock { state in
                if state.suppressedOtherUpUntilNs != 0 && now <= state.suppressedOtherUpUntilNs {
                    state.suppressedOtherUpUntilNs = 0
                    return true
                }
                state.suppressedOtherUpUntilNs = 0
                return false
            }
        }

        if PauseManager.shared.isPausedNow {
            tapLock.withLock { $0.pendingLeftGesture = nil }
            return false
        }

        if type == .otherMouseDown {
            let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
            guard buttonNumber == 2 else { return false }
            let consumed = autoreleasepool { handleMiddleClick(event: event) }
            if consumed {
                tapLock.withLock { $0.suppressedOtherUpUntilNs = now &+ 2_000_000_000 }
            }
            return consumed
        }

        guard type == .leftMouseDown else { return false }

        // Always pass modifier clicks (Control+Click menu, Cmd+Click reveal, Opt+Click hide, Shift+Click) straight to macOS.
        let blockedModifiers: CGEventFlags = [.maskControl, .maskCommand, .maskAlternate, .maskShift]
        if !event.flags.intersection(blockedModifiers).isEmpty {
            tapLock.withLock { $0.pendingLeftGesture = nil }
            return false
        }

        autoreleasepool { handleLeftMouseDown(location: event.location, now: now) }
        return false
    }

    private func handleLeftMouseDown(location: CGPoint, now: UInt64) {
        tapLock.withLock { $0.pendingLeftGesture = nil }

        let (genieEnabled, quitOnClose) = tapLock.withLock {
            ($0.genieMinimizeEnabled, $0.quitOnCloseButton)
        }

        // 1. Dock icon click -> defer action to leftMouseUp so drag-reordering, click-and-hold menu & Force Click stay native.
        if genieEnabled, let dockItem = DockGeometryService.shared.itemAt(location) {
            if let frontApp = NSWorkspace.shared.frontmostApplication,
               doesDockItem(dockItem, match: frontApp) {
                if WindowMinimizer.shared.shouldInterceptFrontmostDockClick(app: frontApp) {
                    tapLock.withLock {
                        $0.pendingLeftGesture = .dockFrontmost(tile: dockItem, app: frontApp, downLocation: location, downTimeNs: now)
                    }
                }
                return
            }
            if dockItem.isRunning, let targetApp = findRunningApp(for: dockItem),
               WindowMinimizer.shared.isAllMinimizedMultiWindow(app: targetApp) {
                tapLock.withLock {
                    $0.pendingLeftGesture = .dockAllMinimizedMulti(tile: dockItem, app: targetApp, downLocation: location, downTimeNs: now)
                }
            }
            return
        }

        // 2. Red close button click (⌘Q on last window) with fast WindowServer titlebar corner pre-filter
        guard quitOnClose, isLocationInsideEligibleTitlebarCorner(location) else {
            return
        }

        handleCloseButtonClick(at: location, now: now)
    }

    private func handleLeftMouseUp(pending: PendingLeftGesture, location: CGPoint, now: UInt64) -> Bool {
        let maxClickDurationNs: UInt64 = 380_000_000 // 380ms: longer presses are Click-and-Hold / Force Click
        let maxClickDrift: CGFloat = 6.0

        switch pending {
        case .dockFrontmost(let tile, let app, let downLoc, let downTimeNs):
            guard now &- downTimeNs <= maxClickDurationNs,
                  hypot(location.x - downLoc.x, location.y - downLoc.y) <= maxClickDrift else {
                return false
            }
            LogService.shared.log(category: "DockMonitor", message: "Dock click-up on frontmost app: \(tile.title)")
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.015) {
                guard !PauseManager.shared.isPausedNow else { return }
                _ = WindowMinimizer.shared.toggleMinimization(app: app)
            }
            // Let Dock finish its own mouseUp tracking cleanly without stuck highlight.
            return false

        case .dockAllMinimizedMulti(let tile, let app, let downLoc, let downTimeNs):
            guard now &- downTimeNs <= maxClickDurationNs,
                  hypot(location.x - downLoc.x, location.y - downLoc.y) <= maxClickDrift else {
                return false
            }
            LogService.shared.log(category: "DockMonitor", message: "Dock click-up restoring multi-window app: \(tile.title)")
            // Let Dock natively activate the app on macOS 14/15 and unminimize the first window, then restore the rest.
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.06) {
                guard !PauseManager.shared.isPausedNow else { return }
                WindowMinimizer.shared.restoreRemainingMinimizedWindows(for: app)
            }
            return false

        case .browserCloseButton(let pid, let app, let targetWindow, let knownWindowIDs, let downLoc, _):
            // Cancel if the user dragged the pointer off the close button before releasing.
            guard isStillOnCloseButton(pid: pid, at: location, downLocation: downLoc) else {
                return false
            }
            guard !WindowClassifier.hasAuxiliaryOrModalWindows(for: pid, excluding: targetWindow),
                  !WindowClassifier.hasActivePictureInPicture(for: app),
                  !WindowClassifier.hasWindowsOnOtherSpaces(for: pid, excludingWindowIDs: knownWindowIDs) else {
                return false
            }
            let appName = app.localizedName ?? (app.bundleIdentifier ?? "Browser")
            LogService.shared.log(category: "CloseButton", message: "Closing last window of browser \(appName) (PID: \(pid)) on mouseUp via ⌘Q")
            HapticFeedbackService.shared.playTap()
            DispatchQueue.main.async {
                app.terminate()
            }
            return true

        case .regularCloseButton(let pid, let app, _, let downLoc, _):
            // Defer AutoQuitter arming to mouseUp so drag-off cancels natively.
            if isStillOnCloseButton(pid: pid, at: location, downLocation: downLoc) {
                let appName = app.localizedName ?? (app.bundleIdentifier ?? "App")
                LogService.shared.log(category: "CloseButton", message: "Arming AutoQuitter for \(appName) (PID: \(pid)) on mouseUp")
                AutoQuitter.shared.armForClose(app: app)
            }
            return false
        }
    }

    private func isStillOnCloseButton(pid: pid_t, at location: CGPoint, downLocation: CGPoint) -> Bool {
        var hitElem: AXUIElement?
        let hitStatus = AXUIElementCopyElementAtPosition(systemWideElement, Float(location.x), Float(location.y), &hitElem)
        if hitStatus == .success, let element = hitElem {
            AXHelper.setTimeout(element, AXHelper.defaultTimeout)
            var hitPID: pid_t = 0
            guard AXHelper.copyString(element, kAXSubroleAttribute as String) == (kAXCloseButtonSubrole as String),
                  AXUIElementGetPid(element, &hitPID) == .success,
                  hitPID == pid else {
                return false
            }
            return true
        }
        return hypot(location.x - downLocation.x, location.y - downLocation.y) <= 8.0
    }

    // MARK: - App Identity Matching (Strict URL-first / BundleID fallback)

    private func doesDockItem(_ item: DockTileInfo, match app: NSRunningApplication) -> Bool {
        if let itemURL = item.url, let appURL = app.bundleURL {
            return itemURL.resolvingSymlinksInPath() == appURL.resolvingSymlinksInPath()
        }
        if let itemBID = item.bundleIdentifier, let appBID = app.bundleIdentifier {
            return itemBID == appBID
        }
        guard !item.title.isEmpty, let appName = app.localizedName, !appName.isEmpty else {
            return false
        }
        return item.title.caseInsensitiveCompare(appName) == .orderedSame
    }

    private func findRunningApp(for dockItem: DockTileInfo) -> NSRunningApplication? {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }

        // Prefer resolved bundleURL over bundleIdentifier to prevent bundle-ID spoofing.
        if let itemURL = dockItem.url {
            let resolvedURL = itemURL.resolvingSymlinksInPath()
            if let match = running.first(where: { $0.bundleURL?.resolvingSymlinksInPath() == resolvedURL }) {
                return match
            }
        }
        if let bid = dockItem.bundleIdentifier,
           let match = running.first(where: { $0.bundleIdentifier == bid }) {
            return match
        }
        guard !dockItem.title.isEmpty else { return nil }
        return running.first { app in
            guard let name = app.localizedName else { return false }
            return name.caseInsensitiveCompare(dockItem.title) == .orderedSame
        }
    }

    // MARK: - Fast In-Memory Close-Button Pre-Filter

    private func isLocationInsideEligibleTitlebarCorner(_ location: CGPoint) -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        for info in windowList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 60, rect.height >= 40 else {
                continue
            }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.05, rect.contains(location) else { continue }

            // Transparent click-through overlays (e.g. screenshot/launcher HUDs) may sit at layer 0
            // with full alpha=1.0; only short-circuit on a corner hit, otherwise keep scanning beneath.
            let topBandMaxY = rect.minY + 48
            if location.y <= topBandMaxY {
                let inLeftCorner = location.x <= rect.minX + 120
                let inRightCorner = location.x >= rect.maxX - 120
                if inLeftCorner || inRightCorner {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Close Button Handling

    private func handleCloseButtonClick(at location: CGPoint, now: UInt64) {
        var hitElem: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWideElement, Float(location.x), Float(location.y), &hitElem) == .success,
              let element = hitElem else {
            return
        }

        AXHelper.setTimeout(element, AXHelper.defaultTimeout)
        guard AXHelper.copyString(element, kAXSubroleAttribute as String) == (kAXCloseButtonSubrole as String) else {
            return
        }

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid != 0 else {
            return
        }

        guard let app = NSRunningApplication(processIdentifier: pid),
              app.activationPolicy == .regular,
              !AppPolicy.isQuitExcluded(app: app) else {
            return
        }

        // Validate that the close button belongs to a top-level window's own kAXCloseButtonAttribute
        guard let targetWindow = WindowClassifier.resolveTopLevelWindow(forCloseButton: element, pid: pid) else {
            return
        }

        let classified: [ClassifiedWindow]
        switch WindowClassifier.classifyWindowsStrict(for: pid) {
        case .ok(let list):
            classified = list
        case .unavailable:
            return
        }
        guard !classified.isEmpty else {
            return
        }

        let knownIDs = Set(classified.compactMap { $0.windowID })
        let hasOtherSpaces = WindowClassifier.hasWindowsOnOtherSpaces(for: pid, excludingWindowIDs: knownIDs)
        let hasActivePiP = WindowClassifier.hasActivePictureInPicture(for: app)
        let hasAuxOrModal = WindowClassifier.hasAuxiliaryOrModalWindows(for: pid, excluding: targetWindow)

        // Never kill (or arm AutoQuitter for!) an app with active PiP, auxiliary windows, or windows on another Space.
        if hasOtherSpaces || hasActivePiP || hasAuxOrModal {
            LogService.shared.log(category: "CloseButton", message: "Skipping close-to-quit for PID \(pid): aux=\(hasAuxOrModal), pip=\(hasActivePiP), otherSpaces=\(hasOtherSpaces)")
            return
        }

        // Defer browser last-window quit to leftMouseUp so dragging off the red button cancels natively.
        if AppPolicy.isSessionPreservingBrowser(bundleIdentifier: app.bundleIdentifier),
           classified.count == 1,
           CFEqual(classified[0].element, targetWindow) {
            let targetPID = pid
            tapLock.withLock {
                $0.pendingLeftGesture = .browserCloseButton(
                    pid: targetPID,
                    app: app,
                    targetWindow: targetWindow,
                    knownWindowIDs: knownIDs,
                    downLocation: location,
                    downTimeNs: now
                )
            }
            return
        }

        // For all non-browser apps (or browsers with 2+ windows), defer AutoQuitter arming to leftMouseUp
        // so dragging off the red close button cancels cleanly.
        let targetPID = pid
        tapLock.withLock {
            $0.pendingLeftGesture = .regularCloseButton(
                pid: targetPID,
                app: app,
                targetWindow: targetWindow,
                downLocation: location,
                downTimeNs: now
            )
        }
    }

    // MARK: - Middle-Click Handling

    private func handleMiddleClick(event: CGEvent) -> Bool {
        let actionRaw = tapLock.withLock { $0.middleClickAction }
        guard actionRaw != "disabled" else { return false }

        let location = event.location
        guard let dockItem = DockGeometryService.shared.itemAt(location) else {
            return false
        }

        let targetApp = findRunningApp(for: dockItem)
        LogService.shared.log(category: "MiddleClick", message: "Middle click on Dock item \(dockItem.title), action: \(actionRaw)")

        switch actionRaw {
        case "newWindow":
            if let app = targetApp {
                DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                    self?.triggerNewWindow(for: app)
                }
                HapticFeedbackService.shared.playTap()
                return true
            } else if let url = dockItem.url {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                    if let error {
                        LogService.shared.log(level: .error, category: "MiddleClick", message: "Failed to launch app: \(error.localizedDescription)")
                    }
                }
                HapticFeedbackService.shared.playTap()
                return true
            }
            return false

        case "quitApp":
            // Explicit middle-click Quit ignores user close-button exclusions & menu-bar protection (still protects Finder/Dock/DockFlow).
            if let app = targetApp, !AppPolicy.isQuitExcluded(app: app, includeUserAndMenuBarExclusions: false) {
                HapticFeedbackService.shared.playTap()
                DispatchQueue.main.async {
                    app.terminate()
                }
                return true
            }
            return false

        case "hideApp":
            if let app = targetApp {
                HapticFeedbackService.shared.playTap()
                DispatchQueue.main.async {
                    app.hide()
                }
                return true
            }
            return false

        default:
            return false
        }
    }

    private func triggerNewWindow(for app: NSRunningApplication) {
        let pid = app.processIdentifier
        switch tryPressNewWindowMenuItem(pid: pid) {
        case .pressed, .foundButDisabled:
            // Respect disabled ⌘N menu items without synthesizing a keystroke bypass.
            WindowMinimizer.activateAppReliably(app)
            return
        case .notFound:
            break
        }

        WindowMinimizer.activateAppReliably(app)

        let keyCode = tapLock.withLock { $0.newWindowKeyCode }

        // Wait up to 400ms for activation before posting layout-aware ⌘N directly to target PID
        let deadline = Date().addingTimeInterval(0.4)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }

        // Use isolated .privateState so physically held Shift/CapsLock/Option never leak into ⌘N.
        guard let src = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(pid)
        keyUp.postToPid(pid)
    }

    private func tryPressNewWindowMenuItem(pid: pid_t) -> NewWindowMenuOutcome {
        let deadline = DispatchTime.now().uptimeNanoseconds &+ 250_000_000 // 250ms total budget
        let axApp = AXUIElementCreateApplication(pid)
        AXHelper.setTimeout(axApp, AXHelper.defaultTimeout)
        guard let menuBar = AXHelper.asElement(AXHelper.copyValue(axApp, kAXMenuBarAttribute as String)) else {
            return .notFound
        }
        AXHelper.setTimeout(menuBar, AXHelper.defaultTimeout)
        guard let menuBarItems = AXHelper.copyValue(menuBar, kAXChildrenAttribute as String) as? [AXUIElement] else {
            return .notFound
        }

        var foundDisabled = false
        // Scan first 4 top-level menus (Apple, App, File, ...) for a direct ⌘N menu item
        for topItem in menuBarItems.prefix(4) {
            if DispatchTime.now().uptimeNanoseconds > deadline { return foundDisabled ? .foundButDisabled : .notFound }
            AXHelper.setTimeout(topItem, AXHelper.defaultTimeout)
            guard let menus = AXHelper.copyValue(topItem, kAXChildrenAttribute as String) as? [AXUIElement] else {
                continue
            }
            for menu in menus {
                if DispatchTime.now().uptimeNanoseconds > deadline { return foundDisabled ? .foundButDisabled : .notFound }
                AXHelper.setTimeout(menu, AXHelper.defaultTimeout)
                guard let entries = AXHelper.copyValue(menu, kAXChildrenAttribute as String) as? [AXUIElement] else {
                    continue
                }
                for entry in entries {
                    if DispatchTime.now().uptimeNanoseconds > deadline { return foundDisabled ? .foundButDisabled : .notFound }
                    AXHelper.setTimeout(entry, AXHelper.defaultTimeout)
                    let cmdChar = AXHelper.copyString(entry, kAXMenuItemCmdCharAttribute as String)
                    let cmdMod = (AXHelper.copyValue(entry, kAXMenuItemCmdModifiersAttribute as String) as? NSNumber)?.intValue ?? 0
                    if cmdChar?.uppercased() == "N" && cmdMod == 0 {
                        let enabled = AXHelper.copyBool(entry, kAXEnabledAttribute as String) ?? true
                        if enabled {
                            if AXUIElementPerformAction(entry, kAXPressAction as CFString) == .success {
                                return .pressed
                            }
                        } else {
                            foundDisabled = true
                        }
                    }
                }
            }
        }
        return foundDisabled ? .foundButDisabled : .notFound
    }

    /// Resolves virtual keycode matching ASCII character `'n'` using the active ASCII-capable layout on the main thread.
    private static func virtualKeyCodeForASCIIChar(_ targetChar: Character) -> CGKeyCode? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let inputSource = (TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
                ?? TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()),
              let rawPtr = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = unsafeBitCast(rawPtr, to: CFData.self)
        guard let bytePtr = CFDataGetBytePtr(layoutData) else { return nil }
        let keyboardLayout = UnsafePointer<UCKeyboardLayout>(OpaquePointer(bytePtr))

        let targetLower = String(targetChar).lowercased()
        for keyCode in 0..<128 {
            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                keyboardLayout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDown),
                UInt32(cmdKey >> 8),
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
            if status == noErr && length > 0 {
                let produced = String(utf16CodeUnits: chars, count: length).lowercased()
                if produced == targetLower {
                    return CGKeyCode(keyCode)
                }
            }
        }
        return nil
    }
}
