import Cocoa

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Low-level Accessibility helpers with bounded IPC timeouts.
enum AXHelper {
    static let defaultTimeout: Float = 0.10
    static let tapTimeout: Float = 0.05

    static func setTimeout(_ element: AXUIElement, _ seconds: Float = defaultTimeout) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    static func asElement(_ ref: AnyObject?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    static func windowID(for element: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &wid) == .success, wid != 0 else {
            return nil
        }
        return wid
    }

    static func copyValueWithStatus(_ element: AXUIElement, _ attribute: String) -> (AXError, AnyObject?) {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return (status, status == .success ? value : nil)
    }

    static func copyValue(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        copyValueWithStatus(element, attribute).1
    }

    static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        copyValue(element, attribute) as? String
    }

    static func copyBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let value = copyValue(element, attribute) else { return nil }
        if let boolVal = value as? Bool { return boolVal }
        if let numVal = value as? NSNumber { return numVal.boolValue }
        return nil
    }

    static func copyURL(_ element: AXUIElement, _ attribute: String = "AXURL") -> URL? {
        guard let value = copyValue(element, attribute) else { return nil }
        if let url = value as? URL { return url }
        if let str = value as? String { return URL(string: str) }
        return nil
    }

    static func copyPoint(_ element: AXUIElement, _ attribute: String = kAXPositionAttribute as String) -> CGPoint? {
        guard let val = copyValue(element, attribute) else { return nil }
        var point = CGPoint.zero
        guard CFGetTypeID(val) == AXValueGetTypeID(),
              AXValueGetValue(val as! AXValue, .cgPoint, &point) else {
            return nil
        }
        return point
    }

    static func copySize(_ element: AXUIElement, _ attribute: String = kAXSizeAttribute as String) -> CGSize? {
        guard let val = copyValue(element, attribute) else { return nil }
        var size = CGSize.zero
        guard CFGetTypeID(val) == AXValueGetTypeID(),
              AXValueGetValue(val as! AXValue, .cgSize, &size) else {
            return nil
        }
        return size
    }

    static func copyFrame(_ element: AXUIElement) -> CGRect? {
        guard let origin = copyPoint(element), let size = copySize(element) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// Shared bundle identity policies for DockFlow.
enum AppPolicy {
    static let systemExcludedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.SystemUIServer",
        "com.apple.WindowManager",
        "com.apple.SecurityAgent",
        "com.apple.controlcenter",
        "com.apple.Spotlight",
        "com.apple.notificationcenterui",
        "com.apple.installer",
        "com.apple.SetupAssistant",
        "com.apple.CoreServicesUIAgent",
        "com.apple.UserNotificationCenter",
        "com.apple.universalaccessAuthWarn",
        "com.apple.systempreferences",
        "com.apple.SystemPreferences"
    ]

    /// Browsers that require pre-close termination (⌘Q) on their last window to preserve tabs/sessions.
    static let sessionPreservingBrowserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "org.chromium.Chromium",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "com.operasoftware.OperaGX",
        "app.zen-browser.zen",
        "com.kagi.kagimacOS"
    ]

    /// Built-in resident menu-bar agents that run as `.regular` while Settings/Dashboard is open.
    static let residentMenuBarBundleIDs: Set<String> = [
        "com.docker.docker",
        "dev.orbstack.OrbStack",
        "com.1password.1password",
        "com.openai.chat",
        "pl.maketheweb.cleanshotx",
        "com.getdropbox.dropbox"
    ]

    static func isQuitExcluded(app: NSRunningApplication, includeUserAndMenuBarExclusions: Bool = true) -> Bool {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        // Fail-safe: never auto-quit unidentified processes without a bundle identifier.
        guard let bid = app.bundleIdentifier, !bid.isEmpty else {
            return true
        }
        if bid == Bundle.main.bundleIdentifier || bid == "com.dockflow.app" || bid == "com.jacktony.dockminimizer" {
            return true
        }
        if systemExcludedBundleIDs.contains(bid) {
            return true
        }
        if let bundlePath = app.bundleURL?.resolvingSymlinksInPath().path,
           bundlePath.hasPrefix("/System/Library/CoreServices/") {
            return true
        }
        if includeUserAndMenuBarExclusions {
            if residentMenuBarBundleIDs.contains(bid) {
                return true
            }
            if AppExclusionManager.shared.isExcluded(bundleIdentifier: bid) {
                return true
            }
        }
        if includeUserAndMenuBarExclusions && WindowClassifier.hasMenuBarStatusItem(for: app.processIdentifier) {
            return true
        }
        return false
    }

    static func isSessionPreservingBrowser(bundleIdentifier: String?) -> Bool {
        guard let bid = bundleIdentifier else { return false }
        return sessionPreservingBrowserBundleIDs.contains(bid)
    }
}

/// Represents a classified user window belonging to a running application.
struct ClassifiedWindow {
    let element: AXUIElement
    let windowID: CGWindowID?
    let isMinimized: Bool
    let isFullScreen: Bool
    let isOnActiveScreenSpace: Bool
}

/// Tri-state query result so transient AX errors fail closed rather than looking like "zero windows".
enum WindowQueryResult<T> {
    case ok(T)
    case unavailable
}

/// Centralized window classifier shared across DockMonitor, WindowMinimizer, and AutoQuitter.
enum WindowClassifier {
    private static let ignoredSubroles: Set<String> = [
        "AXDesktop",
        kAXSystemDialogSubrole as String,
        kAXFloatingWindowSubrole as String,
        "AXPopover",
        "AXSheet",
        "AXUnknown"
    ]

    /// Inspects and classifies top-level user windows for the given PID (returns `[]` if AX is unavailable).
    static func classifyWindows(for pid: pid_t) -> [ClassifiedWindow] {
        switch classifyWindowsStrict(for: pid) {
        case .ok(let windows): return windows
        case .unavailable: return []
        }
    }

    /// Strict variant that distinguishes "zero windows" (`.ok([])`) from transient AX errors (`.unavailable`).
    static func classifyWindowsStrict(for pid: pid_t) -> WindowQueryResult<[ClassifiedWindow]> {
        let axApp = AXUIElementCreateApplication(pid)
        AXHelper.setTimeout(axApp, AXHelper.defaultTimeout)

        let (status, rawValue) = AXHelper.copyValueWithStatus(axApp, kAXWindowsAttribute as String)
        if status == .noValue || status == .attributeUnsupported {
            return .ok([])
        }
        guard status == .success else {
            return .unavailable
        }
        guard let windows = rawValue as? [AXUIElement], !windows.isEmpty else {
            return .ok([])
        }

        let (onScreenWindowIDs, onScreenFrames) = activeOnScreenWindowInfo(for: pid)

        struct RawEntry {
            let element: AXUIElement
            let windowID: CGWindowID?
            let subrole: String
            let frame: CGRect
            let isMinimized: Bool
            let isFullScreen: Bool
            let hasCloseButton: Bool
            let hasMinimizeButton: Bool
        }

        var rawEntries: [RawEntry] = []
        var hasStandardWindow = false

        for win in windows {
            AXHelper.setTimeout(win, AXHelper.defaultTimeout)
            let role = AXHelper.copyString(win, kAXRoleAttribute as String) ?? ""
            if role == (kAXSheetRole as String) { continue }

            let subrole = AXHelper.copyString(win, kAXSubroleAttribute as String) ?? ""
            if ignoredSubroles.contains(subrole) { continue }

            let isModal = AXHelper.copyBool(win, kAXModalAttribute as String) ?? false
            if isModal { continue }

            let isMinimized = AXHelper.copyBool(win, kAXMinimizedAttribute as String) ?? false
            let frame = isMinimized ? .zero : (AXHelper.copyFrame(win) ?? .zero)

            if !isMinimized && (frame.width < 40 || frame.height < 40) {
                continue
            }

            let isFullScreen = isMinimized ? false : (AXHelper.copyBool(win, "AXFullScreen") ?? false)

            let isStandard = (subrole == (kAXStandardWindowSubrole as String))
            if isStandard {
                hasStandardWindow = true
            }

            let hasCloseButton: Bool
            let hasMinimizeButton: Bool
            if isStandard {
                hasCloseButton = true
                hasMinimizeButton = true
            } else {
                hasCloseButton = AXHelper.copyValue(win, kAXCloseButtonAttribute as String) != nil
                hasMinimizeButton = AXHelper.copyValue(win, kAXMinimizeButtonAttribute as String) != nil
            }

            let wid = AXHelper.windowID(for: win)
            rawEntries.append(RawEntry(
                element: win,
                windowID: wid,
                subrole: subrole,
                frame: frame,
                isMinimized: isMinimized,
                isFullScreen: isFullScreen,
                hasCloseButton: hasCloseButton,
                hasMinimizeButton: hasMinimizeButton
            ))
        }

        var result: [ClassifiedWindow] = []
        for entry in rawEntries {
            let qualifies: Bool
            if entry.subrole == (kAXStandardWindowSubrole as String) {
                qualifies = true
            } else if entry.subrole == (kAXDialogSubrole as String) {
                // Include top-level non-modal AXDialog windows (e.g. Safari PWAs) when they are primary app windows.
                qualifies = !hasStandardWindow && (entry.hasCloseButton || entry.hasMinimizeButton)
            } else if entry.subrole.isEmpty {
                qualifies = (entry.hasCloseButton || entry.hasMinimizeButton) && (entry.isMinimized || (entry.frame.width >= 80 && entry.frame.height >= 80))
            } else {
                qualifies = false
            }

            guard qualifies else { continue }

            let isOnSpace: Bool
            if entry.isMinimized {
                isOnSpace = false
            } else if let wid = entry.windowID, !onScreenWindowIDs.isEmpty {
                // Exact CGWindowID match prevents false positives across Spaces with identical maximized CGRects.
                isOnSpace = onScreenWindowIDs.contains(wid)
            } else if onScreenFrames.isEmpty {
                // If WindowServer reports zero layer-0 windows, window is hidden or off-Space.
                isOnSpace = false
            } else {
                isOnSpace = onScreenFrames.contains { wsRect in
                    abs(wsRect.origin.x - entry.frame.origin.x) <= 12 &&
                    abs(wsRect.origin.y - entry.frame.origin.y) <= 12 &&
                    abs(wsRect.width - entry.frame.width) <= 12 &&
                    abs(wsRect.height - entry.frame.height) <= 12
                }
            }

            result.append(ClassifiedWindow(
                element: entry.element,
                windowID: entry.windowID,
                isMinimized: entry.isMinimized,
                isFullScreen: entry.isFullScreen,
                isOnActiveScreenSpace: isOnSpace
            ))
        }

        return .ok(result)
    }

    /// Checks whether the application currently presents a modal sheet or save prompt dialog.
    /// Fails closed (returns `true`) if Accessibility IPC times out or exceeds the wall-clock budget.
    static func hasOpenModalOrSheet(for pid: pid_t) -> Bool {
        switch hasOpenModalOrSheetStrict(for: pid) {
        case .ok(let hasModal): return hasModal
        case .unavailable: return true
        }
    }

    /// Bounded tri-state sheet/modal check with per-child timeout and 150ms wall-clock budget.
    static func hasOpenModalOrSheetStrict(for pid: pid_t) -> WindowQueryResult<Bool> {
        let deadline = DispatchTime.now().uptimeNanoseconds &+ 150_000_000 // 150ms budget
        let axApp = AXUIElementCreateApplication(pid)
        AXHelper.setTimeout(axApp, AXHelper.tapTimeout)

        let (status, rawValue) = AXHelper.copyValueWithStatus(axApp, kAXWindowsAttribute as String)
        if status == .noValue || status == .attributeUnsupported {
            return .ok(false)
        }
        guard status == .success else {
            return .unavailable
        }
        guard let windows = rawValue as? [AXUIElement] else {
            return .ok(false)
        }

        for win in windows.prefix(16) {
            if DispatchTime.now().uptimeNanoseconds > deadline {
                return .unavailable
            }
            AXHelper.setTimeout(win, AXHelper.tapTimeout)
            let role = AXHelper.copyString(win, kAXRoleAttribute as String) ?? ""
            let subrole = AXHelper.copyString(win, kAXSubroleAttribute as String) ?? ""
            let isModal = AXHelper.copyBool(win, kAXModalAttribute as String) ?? false
            if role == (kAXSheetRole as String) || subrole == "AXSheet" || isModal {
                return .ok(true)
            }
            if let children = AXHelper.copyValue(win, kAXChildrenAttribute as String) as? [AXUIElement] {
                for child in children.prefix(32) {
                    if DispatchTime.now().uptimeNanoseconds > deadline {
                        return .unavailable
                    }
                    AXHelper.setTimeout(child, AXHelper.tapTimeout)
                    let childRole = AXHelper.copyString(child, kAXRoleAttribute as String) ?? ""
                    let childSubrole = AXHelper.copyString(child, kAXSubroleAttribute as String) ?? ""
                    if childRole == (kAXSheetRole as String) || childSubrole == "AXSheet" {
                        return .ok(true)
                    }
                }
            }
        }
        return .ok(false)
    }

    /// Returns true if WindowServer reports any visible layer-0 window owned by `pid`.
    static func hasVisibleLayerZeroWindows(for pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 40, rect.height >= 40 else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            if alpha > 0.05 {
                return true
            }
        }
        return false
    }

    /// Validates that a hit AXCloseButton belongs to a top-level window's own kAXCloseButtonAttribute (not a tab/sheet/popover).
    static func resolveTopLevelWindow(forCloseButton hitElement: AXUIElement, pid: pid_t) -> AXUIElement? {
        AXHelper.setTimeout(hitElement, AXHelper.defaultTimeout)
        var current: AXUIElement = hitElement
        var owningWindow: AXUIElement?

        for _ in 0..<4 {
            guard let parent = AXHelper.copyValue(current, kAXParentAttribute as String),
                  let parentElem = AXHelper.asElement(parent) else {
                break
            }
            AXHelper.setTimeout(parentElem, AXHelper.defaultTimeout)
            let role = AXHelper.copyString(parentElem, kAXRoleAttribute as String) ?? ""
            if role == (kAXWindowRole as String) {
                owningWindow = parentElem
                break
            }
            if role == (kAXSheetRole as String) || role == (kAXPopoverRole as String) || role == "AXTabGroup" {
                return nil
            }
            current = parentElem
        }

        guard let window = owningWindow else { return nil }
        guard let winCloseButton = AXHelper.copyValue(window, kAXCloseButtonAttribute as String) else {
            return nil
        }

        // Reject tab close buttons or embedded controls whose AXCloseButton does not equal the hit element.
        guard CFEqual(winCloseButton, hitElement) else {
            return nil
        }

        let subrole = AXHelper.copyString(window, kAXSubroleAttribute as String) ?? ""
        if ignoredSubroles.contains(subrole) {
            return nil
        }
        if AXHelper.copyBool(window, kAXModalAttribute as String) == true {
            return nil
        }

        // Ensure AXDialog only qualifies if it's a primary window (app has no AXStandardWindow).
        if subrole == (kAXDialogSubrole as String) {
            let classified = classifyWindows(for: pid)
            let matchesClassified = classified.contains { CFEqual($0.element, window) }
            if !matchesClassified {
                return nil
            }
        }

        return window
    }

    /// Checks whether a browser or app has additional non-primary windows (extra windows, DevTools, PiP, downloads)
    /// or open sheets/modals besides `primaryWindow`, preventing premature instant termination.
    static func hasAuxiliaryOrModalWindows(for pid: pid_t, excluding primaryWindow: AXUIElement? = nil) -> Bool {
        if hasOpenModalOrSheet(for: pid) {
            return true
        }

        let axApp = AXUIElementCreateApplication(pid)
        AXHelper.setTimeout(axApp, AXHelper.defaultTimeout)

        guard let windows = AXHelper.copyValue(axApp, kAXWindowsAttribute as String) as? [AXUIElement] else {
            return false
        }

        let helperIgnoredSubroles: Set<String> = [
            "AXDesktop",
            kAXSystemDialogSubrole as String,
            "AXPopover",
            "AXUnknown"
        ]

        for win in windows {
            if let primaryWindow, CFEqual(win, primaryWindow) {
                continue
            }

            AXHelper.setTimeout(win, AXHelper.defaultTimeout)
            let role = AXHelper.copyString(win, kAXRoleAttribute as String) ?? ""
            let subrole = AXHelper.copyString(win, kAXSubroleAttribute as String) ?? ""
            let isModal = AXHelper.copyBool(win, kAXModalAttribute as String) ?? false
            if role == (kAXSheetRole as String) || subrole == "AXSheet" || isModal {
                return true
            }

            if helperIgnoredSubroles.contains(subrole) {
                continue
            }

            let isMinimized = AXHelper.copyBool(win, kAXMinimizedAttribute as String) ?? false
            if isMinimized {
                return true
            }

            let frame = AXHelper.copyFrame(win) ?? .zero
            guard frame.width >= 80 && frame.height >= 60 else {
                continue
            }

            let hasClose = AXHelper.copyValue(win, kAXCloseButtonAttribute as String) != nil
            let hasMin = AXHelper.copyValue(win, kAXMinimizeButtonAttribute as String) != nil
            if subrole == (kAXStandardWindowSubrole as String) ||
               subrole == (kAXDialogSubrole as String) ||
               subrole == (kAXFloatingWindowSubrole as String) ||
               hasClose ||
               hasMin {
                return true
            }
        }

        return false
    }

    /// Detects active Picture-in-Picture windows for Safari (`com.apple.PIPAgent` runs in a separate PID).
    static func hasActivePictureInPicture(for app: NSRunningApplication) -> Bool {
        guard let bid = app.bundleIdentifier,
              bid == "com.apple.Safari" || bid == "com.apple.SafariTechnologyPreview" else {
            return false
        }
        let pipPIDs = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.PIPAgent")
                .map { $0.processIdentifier }
        )
        guard !pipPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  pipPIDs.contains(ownerPID),
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 60, rect.height >= 40 else {
                continue
            }
            return true
        }
        return false
    }

    /// Returns true if the process owns real layer-0 windows on another Mission Control / Fullscreen Space.
    /// Excludes empty-titled untitled helper windows (when titles are exposed) and AppKit/WebKit's hidden
    /// 500x500 bottom-left placeholder backing window observed on Safari WebApps.
    static func hasWindowsOnOtherSpaces(for pid: pid_t, excludingWindowIDs knownIDs: Set<CGWindowID>) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let widNum = info[kCGWindowNumber as String] as? NSNumber else {
                continue
            }
            let wid = CGWindowID(widNum.uint32Value)
            if knownIDs.contains(wid) {
                continue
            }
            let isOnScreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
            if isOnScreen {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.05,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 80, rect.height >= 80 else {
                continue
            }
            // Skip AppKit/WebKit hidden 500x500 bottom-left placeholder windows (e.g. Safari WebApps).
            if abs(rect.width - 500) <= 2 && abs(rect.height - 500) <= 2 &&
               abs(rect.origin.x) <= 2 && abs(rect.maxY - mainHeight) <= 4 {
                continue
            }
            // When macOS exposes window names (Screen Recording granted), skip nameless helper windows.
            if let winName = info[kCGWindowName as String] as? String, winName.isEmpty {
                continue
            }
            return true
        }
        return false
    }

    /// Detects whether a process exposes a menu-bar status item (protects Docker, OrbStack, 1Password, ChatGPT, etc.).
    static func hasMenuBarStatusItem(for pid: pid_t) -> Bool {
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(pid)
            AXHelper.setTimeout(axApp, AXHelper.defaultTimeout)
            if let extras = AXHelper.asElement(AXHelper.copyValue(axApp, kAXExtrasMenuBarAttribute as String)) {
                AXHelper.setTimeout(extras, AXHelper.defaultTimeout)
                if let children = AXHelper.copyValue(extras, kAXChildrenAttribute as String) as? [AXUIElement],
                   !children.isEmpty {
                    return true
                }
            }
        }

        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == statusLayer,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.minY <= 12,
                  rect.height >= 16, rect.height <= 48,
                  rect.width >= 10, rect.width <= 300 else {
                continue
            }
            return true
        }
        return false
    }

    /// Returns on-screen layer-0 `CGWindowID`s and Quartz rectangles for the given PID.
    private static func activeOnScreenWindowInfo(for pid: pid_t) -> (Set<CGWindowID>, [CGRect]) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return ([], [])
        }

        var ids = Set<CGWindowID>()
        var frames: [CGRect] = []
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if rect.width >= 40 && rect.height >= 40 {
                frames.append(rect)
                if let widNum = info[kCGWindowNumber as String] as? NSNumber {
                    ids.insert(CGWindowID(widNum.uint32Value))
                }
            }
        }
        return (ids, frames)
    }
}
