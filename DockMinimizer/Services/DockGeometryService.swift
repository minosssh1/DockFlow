import Cocoa
import os

/// Cached Dock tile representation in global Quartz display coordinates.
struct DockTileInfo {
    let rect: CGRect
    let title: String
    let url: URL?
    let bundleIdentifier: String?
    let isRunning: Bool
}

private struct DockGeometrySnapshot {
    var dockBounds: CGRect = .zero
    var items: [DockTileInfo] = []
    var displayBounds: [CGRect] = []
    var orientation: String = "bottom"
    var bundleIDCache: [String: String] = [:]
}

private func dockObserverCallback(
    observer: AXObserver,
    element: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let service = Unmanaged<DockGeometryService>.fromOpaque(refcon).takeUnretainedValue()
    service.scheduleRefresh()
}

/// Maintains an asynchronous, lock-guarded cache of Dock item rectangles and screen bounds in Quartz coordinates.
final class DockGeometryService {
    static let shared = DockGeometryService()

    private let stateLock = OSAllocatedUnfairLock<DockGeometrySnapshot>(initialState: DockGeometrySnapshot())
    private let refreshQueue = DispatchQueue(label: "com.dockflow.app.dockgeometry", qos: .userInteractive)

    private var dockObserver: AXObserver?
    private var observedDockPID: pid_t = 0
    private let observedPIDLock = OSAllocatedUnfairLock<pid_t>(initialState: 0)
    private var lastSyncRefreshNs: UInt64 = 0
    private var pendingRefreshWorkItem: DispatchWorkItem?

    private init() {
        refreshDisplayBounds()
        startObservers()
        scheduleRefresh()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        detachObserver()
    }

    // MARK: - Public Lookup (Zero-IPC Fast Path)

    /// Returns the Dock application tile under `clickPoint` (Quartz top-left global coordinates).
    /// Zero-IPC fast path outside the cached Dock edge/bounds; when inside the Dock area, checks
    /// the real `AXList` tile area (not Dock's fullscreen layer-20 overlay) and runs a live AX hit-test
    /// so magnified Dock icons always resolve to the tile actually under the cursor.
    func itemAt(_ clickPoint: CGPoint) -> DockTileInfo? {
        let snapshot = stateLock.withLock { $0 }

        let expandedDock = snapshot.dockBounds.isEmpty ? .zero : snapshot.dockBounds.insetBy(dx: -48, dy: -48)
        let nearEdge = snapshot.dockBounds.isEmpty && isNearDockEdge(clickPoint, displayBounds: snapshot.displayBounds, orientation: snapshot.orientation)
        guard expandedDock.contains(clickPoint) || nearEdge else {
            return nil
        }

        // Live AX hit-test guarantees we never act on a stale cached tile during Magnification, Auto-hide, or Fullscreen.
        return liveDockItemAt(clickPoint)
    }

    private static func currentDockOrientation() -> String {
        (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String)?.lowercased() ?? "bottom"
    }

    private func cachedBundleID(for url: URL) -> String? {
        let key = url.standardizedFileURL.path
        if let hit = stateLock.withLock({ $0.bundleIDCache[key] }) {
            return hit.isEmpty ? nil : hit
        }
        let bid = Bundle(url: url)?.bundleIdentifier ?? ""
        stateLock.withLock { $0.bundleIDCache[key] = bid }
        return bid.isEmpty ? nil : bid
    }

    private func liveDockItemAt(_ point: CGPoint) -> DockTileInfo? {
        guard AXIsProcessTrusted(),
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        let dockPID = dockApp.processIdentifier
        let systemWide = AXUIElementCreateSystemWide()
        AXHelper.setTimeout(systemWide, AXHelper.tapTimeout)

        var hitElem: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hitElem) == .success,
              let startElement = hitElem else {
            return nil
        }

        var current: AXUIElement? = startElement
        for _ in 0..<3 {
            guard let elem = current else { break }
            AXHelper.setTimeout(elem, AXHelper.tapTimeout)

            var pid: pid_t = 0
            guard AXUIElementGetPid(elem, &pid) == .success, pid == dockPID else {
                // Cursor hit another application's window (e.g. Auto-hide / Fullscreen), never fall back to stale cache.
                return nil
            }

            if AXHelper.copyString(elem, kAXSubroleAttribute as String) == "AXApplicationDockItem" {
                let rect = AXHelper.copyFrame(elem) ?? .zero
                let title = AXHelper.copyString(elem, kAXTitleAttribute as String) ?? ""
                let url = AXHelper.copyURL(elem, "AXURL")
                let bundleID = url.flatMap { cachedBundleID(for: $0) }
                let isRunning = AXHelper.copyBool(elem, "AXIsApplicationRunning") ?? false
                return DockTileInfo(
                    rect: rect,
                    title: title,
                    url: url,
                    bundleIdentifier: bundleID,
                    isRunning: isRunning
                )
            }

            current = AXHelper.asElement(AXHelper.copyValue(elem, kAXParentAttribute as String))
        }
        return nil
    }

    func scheduleRefresh() {
        refreshQueue.async { [weak self] in
            guard let self else { return }
            self.pendingRefreshWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                _ = self?.performRefreshSync()
            }
            self.pendingRefreshWorkItem = work
            // Coalesce bursty Dock AX notifications into a single IPC refresh after animations settle
            self.refreshQueue.asyncAfter(deadline: .now() + 0.10, execute: work)
        }
    }

    func rebuildObserverIfTrusted() {
        DispatchQueue.main.async { [weak self] in
            self?.attachObserverIfNeeded()
        }
        scheduleRefresh()
    }

    // MARK: - Observers

    private func startObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            self,
            selector: #selector(workspaceAppsChanged(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        wsCenter.addObserver(
            self,
            selector: #selector(workspaceAppsChanged(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )

        DispatchQueue.main.async { [weak self] in
            self?.attachObserverIfNeeded()
        }
    }

    @objc private func screenParametersChanged() {
        refreshDisplayBounds()
        scheduleRefresh()
    }

    @objc private func workspaceAppsChanged(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == "com.apple.dock" {
            DispatchQueue.main.async { [weak self] in
                self?.detachObserverOnMain()
                self?.attachObserverIfNeeded()
                self?.scheduleRefresh()
            }
        } else {
            scheduleRefresh()
        }
    }

    private func attachObserverIfNeeded() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.attachObserverIfNeeded()
            }
            return
        }

        guard AXIsProcessTrusted(),
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return
        }

        let pid = dockApp.processIdentifier
        if dockObserver != nil && observedDockPID == pid {
            return
        }

        detachObserverOnMain()

        var observer: AXObserver?
        guard AXObserverCreate(pid, dockObserverCallback, &observer) == .success,
              let axObserver = observer else {
            return
        }

        let dockRef = AXUIElementCreateApplication(pid)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [String] = [
            kAXLayoutChangedNotification as String,
            kAXMovedNotification as String,
            kAXResizedNotification as String,
            kAXCreatedNotification as String,
            kAXUIElementDestroyedNotification as String
        ]

        var registeredCount = 0
        for notif in notifications {
            let err = AXObserverAddNotification(axObserver, dockRef, notif as CFString, selfPtr)
            if err == .success || err == .notificationAlreadyRegistered {
                registeredCount += 1
            }
        }

        guard registeredCount > 0 else {
            return
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .commonModes)
        dockObserver = axObserver
        observedDockPID = pid
        observedPIDLock.withLock { $0 = pid }
    }

    private func detachObserverOnMain() {
        if let observer = dockObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            dockObserver = nil
        }
        observedDockPID = 0
        observedPIDLock.withLock { $0 = 0 }
    }

    private func detachObserver() {
        if Thread.isMainThread {
            detachObserverOnMain()
        } else {
            DispatchQueue.main.sync {
                detachObserverOnMain()
            }
        }
    }

    // MARK: - Refresh Logic

    private func refreshDisplayBounds() {
        let displays = Self.activeDisplayBounds()
        stateLock.withLock { $0.displayBounds = displays }
    }

    private func performRefreshSync() -> DockGeometrySnapshot {
        var displays = stateLock.withLock { $0.displayBounds }
        if displays.isEmpty {
            displays = Self.activeDisplayBounds()
        }
        guard AXIsProcessTrusted(),
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            let empty = DockGeometrySnapshot(dockBounds: .zero, items: [], displayBounds: displays)
            stateLock.withLock { $0 = empty }
            return empty
        }

        if observedPIDLock.withLock({ $0 }) != dockApp.processIdentifier {
            DispatchQueue.main.async { [weak self] in
                self?.attachObserverIfNeeded()
            }
        }

        let dockRef = AXUIElementCreateApplication(dockApp.processIdentifier)
        AXHelper.setTimeout(dockRef, 0.03)

        guard let children = AXHelper.copyValue(dockRef, kAXChildrenAttribute as String) as? [AXUIElement] else {
            let snap = DockGeometrySnapshot(dockBounds: .zero, items: [], displayBounds: displays)
            stateLock.withLock { $0 = snap }
            return snap
        }

        var dockBounds = CGRect.zero
        var parsedItems: [DockTileInfo] = []

        for child in children {
            AXHelper.setTimeout(child, 0.025)
            guard AXHelper.copyString(child, kAXRoleAttribute as String) == (kAXListRole as String) else {
                continue
            }

            if let listFrame = AXHelper.copyFrame(child) {
                dockBounds = dockBounds.isEmpty ? listFrame : dockBounds.union(listFrame)
            }

            guard let items = AXHelper.copyValue(child, kAXChildrenAttribute as String) as? [AXUIElement] else {
                continue
            }

            for item in items {
                AXHelper.setTimeout(item, 0.02)
                guard let subrole = AXHelper.copyString(item, kAXSubroleAttribute as String),
                      subrole == "AXApplicationDockItem" else {
                    continue
                }

                guard let rect = AXHelper.copyFrame(item), rect.width > 0, rect.height > 0 else {
                    continue
                }

                let title = AXHelper.copyString(item, kAXTitleAttribute as String) ?? ""
                let url = AXHelper.copyURL(item, "AXURL")
                let bundleID = url.flatMap { Bundle(url: $0)?.bundleIdentifier }
                let isRunning = AXHelper.copyBool(item, "AXIsApplicationRunning") ?? false

                parsedItems.append(DockTileInfo(
                    rect: rect,
                    title: title,
                    url: url,
                    bundleIdentifier: bundleID,
                    isRunning: isRunning
                ))
            }
        }

        let orientation = Self.currentDockOrientation()
        let existingCache = stateLock.withLock { $0.bundleIDCache }
        let snapshot = DockGeometrySnapshot(
            dockBounds: dockBounds,
            items: parsedItems,
            displayBounds: displays,
            orientation: orientation,
            bundleIDCache: existingCache
        )
        stateLock.withLock { $0 = snapshot }
        return snapshot
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        return displayIDs.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
    }

    private func isNearDockEdge(_ point: CGPoint, displayBounds: [CGRect], orientation: String) -> Bool {
        let edgeThreshold: CGFloat = 140
        for bounds in displayBounds {
            guard bounds.contains(point) else { continue }
            switch orientation {
            case "left":
                if point.x <= bounds.minX + edgeThreshold { return true }
            case "right":
                if point.x >= bounds.maxX - edgeThreshold { return true }
            default:
                if point.y >= bounds.maxY - edgeThreshold { return true }
            }
        }
        return false
    }
}
