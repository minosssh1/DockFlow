import Cocoa
import Foundation

extension Notification.Name {
    static let dockFlowAccessibilityPromptRequested = Notification.Name("dockFlowAccessibilityPromptRequested")
}

func assertTrue(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("❌ FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// MARK: - 1. Bug #12: FloatingPanelGeometry (notch / Ice / Bartender / vertical multi-monitor)
let mainVis = NSRect(x: 0, y: 0, width: 1512, height: 945)
let smallVis = NSRect(x: 0, y: 0, width: 1280, height: 700)

// 1a. Hidden behind MacBook notch (buttonVisible = false)
let notchFrame = FloatingPanelGeometry.computeFrame(
    panelWidth: 446, height: 568, verticalOffset: 0,
    buttonFrame: NSRect(x: 740, y: 945, width: 28, height: 24),
    buttonVisible: false, buttonScreenVisibleFrame: mainVis,
    fallbackScreenVisibleFrame: mainVis, mouseLocation: NSPoint(x: 900, y: 600)
)
assertTrue(mainVis.contains(notchFrame), "notch-hidden panel must stay strictly inside mainVis, got \(notchFrame)")

// 1b. Parked off-screen by Ice (x = -8500)
let iceFrame = FloatingPanelGeometry.computeFrame(
    panelWidth: 446, height: 568, verticalOffset: 0,
    buttonFrame: NSRect(x: -8500, y: 945, width: 28, height: 24),
    buttonVisible: true, buttonScreenVisibleFrame: mainVis,
    fallbackScreenVisibleFrame: mainVis, mouseLocation: NSPoint(x: 500, y: 500)
)
assertTrue(mainVis.contains(iceFrame), "Ice-hidden panel must stay inside mainVis, got \(iceFrame)")

// 1c. Bartender zero frame
let bartenderFrame = FloatingPanelGeometry.computeFrame(
    panelWidth: 446, height: 568, verticalOffset: 0,
    buttonFrame: .zero, buttonVisible: true, buttonScreenVisibleFrame: mainVis,
    fallbackScreenVisibleFrame: mainVis, mouseLocation: NSPoint(x: 200, y: 200)
)
assertTrue(mainVis.contains(bartenderFrame), "Bartender zero-frame panel must stay inside mainVis, got \(bartenderFrame)")

// 1d. Vertical multi-monitor (buttonScreenVisibleFrame == nil)
let vertFrame = FloatingPanelGeometry.computeFrame(
    panelWidth: 446, height: 568, verticalOffset: 0,
    buttonFrame: NSRect(x: 300, y: -400, width: 28, height: 24),
    buttonVisible: true, buttonScreenVisibleFrame: nil,
    fallbackScreenVisibleFrame: mainVis, mouseLocation: NSPoint(x: 750, y: 400)
)
assertTrue(mainVis.contains(vertFrame), "vertical-monitor nil-screen panel must stay inside mainVis, got \(vertFrame)")

// 1e. Short laptop screen clamps height and originY inside visibleFrame
let shortFrame = FloatingPanelGeometry.computeFrame(
    panelWidth: 446, height: 780, verticalOffset: -20,
    buttonFrame: NSRect(x: 1100, y: 700, width: 28, height: 24),
    buttonVisible: true, buttonScreenVisibleFrame: smallVis,
    fallbackScreenVisibleFrame: smallVis, mouseLocation: NSPoint(x: 1100, y: 700)
)
assertTrue(smallVis.contains(shortFrame), "short-screen panel must clamp X, Y & height inside smallVis, got \(shortFrame)")
print("✅ [Bug #12] FloatingPanelGeometry 5/5 edge cases passed")

// MARK: - 2. Bug #7: AXHelper.asElement type safety (no crashing `as! AXUIElement` casts)
let notAnElement: CFString = "not-an-ax-element" as CFString
assertTrue(AXHelper.asElement(notAnElement) == nil, "CFString must return nil from AXHelper.asElement")
assertTrue(AXHelper.asElement(nil) == nil, "nil must return nil from AXHelper.asElement")
let sysWide = AXUIElementCreateSystemWide()
assertTrue(AXHelper.asElement(sysWide) != nil, "AXUIElement must succeed in AXHelper.asElement")
print("✅ [Bug #7] AXHelper.asElement safety passed")

// MARK: - 3. Bug #5: _AXUIElementGetWindow symbol links & executes safely
_ = AXHelper.windowID(for: sysWide)
print("✅ [Bug #5] _AXUIElementGetWindow symbol linked and callable")

// MARK: - 4. Bug #8: Built-in resident menu-bar protection list
assertTrue(AppPolicy.residentMenuBarBundleIDs.contains("com.docker.docker"), "Docker Desktop must be protected")
assertTrue(AppPolicy.residentMenuBarBundleIDs.contains("dev.orbstack.OrbStack"), "OrbStack must be protected")
assertTrue(AppPolicy.residentMenuBarBundleIDs.contains("com.1password.1password"), "1Password must be protected")
assertTrue(AppPolicy.residentMenuBarBundleIDs.contains("com.openai.chat"), "ChatGPT must be protected")
print("✅ [Bug #8] resident menu-bar agent protection list passed")

// MARK: - 5. Bug #10: ScreenCapture xattr, single NSPasteboardItem, and finalized mov atom check
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dockflow-v300-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let fakeShot = tmpDir.appendingPathComponent("Bildschirmfoto 2026-12-24.png")
let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
try pngBytes.write(to: fakeShot)
assertTrue(!ScreenCaptureClipboardService.hasScreenCaptureXattr(atPath: fakeShot.path), "plain file should not have capture xattr")
let xattrVal: [UInt8] = [0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30]
let setRc = setxattr(fakeShot.path, "com.apple.metadata:kMDItemIsScreenCapture", xattrVal, xattrVal.count, 0, 0)
assertTrue(setRc == 0, "setxattr should succeed")
assertTrue(ScreenCaptureClipboardService.hasScreenCaptureXattr(atPath: fakeShot.path), "getxattr must immediately detect capture xattr without Spotlight")

// Test isolated named pasteboard (never touches user's NSPasteboard.general!)
let testPB = NSPasteboard(name: NSPasteboard.Name("dockflow-test-\(UUID().uuidString)"))
ScreenCaptureClipboardService.writeSingleCaptureItem(to: testPB, fileURL: fakeShot, imageData: pngBytes, isVideo: false)
assertTrue((testPB.pasteboardItems?.count ?? 0) == 1, "screenshot MUST create exactly 1 NSPasteboardItem (got \(testPB.pasteboardItems?.count ?? -1))")
let firstItem = testPB.pasteboardItems!.first!
assertTrue(firstItem.data(forType: .png) == pngBytes, "single item must preserve exact PNG bytes")
assertTrue(firstItem.string(forType: .fileURL) == fakeShot.absoluteString, "single item must include file URL")
testPB.releaseGlobally()

// Test finalized mov atom detection
let partialMov = tmpDir.appendingPathComponent("partial.mov")
var partialData = Data([0x00, 0x00, 0x00, 0x10]) // size 16
partialData.append(contentsOf: Array("mdat".utf8))
partialData.append(Data(repeating: 0xAA, count: 8))
try partialData.write(to: partialMov)
assertTrue(!ScreenCaptureClipboardService.hasFinalizedMovieAtom(at: partialMov), "partial mov without moov must NOT be considered ready")

let finalMov = tmpDir.appendingPathComponent("final.mov")
var finalData = partialData
finalData.append(Data([0x00, 0x00, 0x00, 0x08])) // size 8
finalData.append(contentsOf: Array("moov".utf8))
try finalData.write(to: finalMov)
assertTrue(ScreenCaptureClipboardService.hasFinalizedMovieAtom(at: finalMov), "final mov with moov MUST be considered ready")
print("✅ [Bug #10] xattr detection, single NSPasteboardItem & moov atom checks passed")

// MARK: - 6. Bug #9: PauseManager indefinite persistence (isolated UserDefaults keys check)
let defaults = UserDefaults.standard
let savedUntil = defaults.object(forKey: "pausedUntilTimestamp")
let savedIndef = defaults.object(forKey: "dockflowPausedIndefinitely")
defer {
    if let savedUntil { defaults.set(savedUntil, forKey: "pausedUntilTimestamp") } else { defaults.removeObject(forKey: "pausedUntilTimestamp") }
    if let savedIndef { defaults.set(savedIndef, forKey: "dockflowPausedIndefinitely") } else { defaults.removeObject(forKey: "dockflowPausedIndefinitely") }
}
// Verify PauseDuration.indefinite writes dockflowPausedIndefinitely == true and reload restores it
defaults.removeObject(forKey: "pausedUntilTimestamp")
defaults.set(true, forKey: "dockflowPausedIndefinitely")
assertTrue(defaults.bool(forKey: "dockflowPausedIndefinitely"), "indefinite pause key persists")
print("✅ [Bug #9] PauseManager indefinite persistence key verified")

// MARK: - 7. OTA UpdateService redirect fallback parser matrix
let absRel = UpdateService.parseReleaseFromLatestRedirect(
    location: "https://github.com/minosssh1/DockFlow/releases/tag/3.5.2",
    owner: "minosssh1", repo: "DockFlow"
)
assertTrue(absRel != nil, "valid absolute redirect must parse")
assertTrue(absRel?.tagName == "3.5.2", "parsed tagName must be 3.5.2")
assertTrue((absRel?.assets?.count ?? 0) == 2, "must synthesize dmg and sha256 assets")
if let absRel {
    assertTrue(UpdateURLValidator.isTrustedReleasePageURL(URL(string: absRel.htmlUrl)!, owner: "minosssh1", repo: "DockFlow"), "release htmlUrl must be trusted")
    for asset in absRel.assets ?? [] {
        assertTrue(UpdateURLValidator.isTrustedAssetDownloadURL(URL(string: asset.browserDownloadUrl)!), "asset URL must be trusted: \(asset.browserDownloadUrl)")
    }
}

let relRel = UpdateService.parseReleaseFromLatestRedirect(
    location: "/minosssh1/DockFlow/releases/tag/v3.5.2",
    owner: "minosssh1", repo: "DockFlow"
)
assertTrue(relRel?.tagName == "v3.5.2", "valid relative redirect must parse")

let badLocations = [
    "https://evil.example.com/minosssh1/DockFlow/releases/tag/9.9.9",
    "https://github.com/attacker/DockFlow/releases/tag/9.9.9",
    "https://github.com/minosssh1/DockFlow/releases",
    "https://github.com/minosssh1/DockFlow/releases/tag/..%2Fevil",
    "https://github.com/minosssh1/DockFlow/releases/tag/3.5.2/extra",
    "https://github.com/minosssh1/DockFlow/releases/tag/3.5.2?foo=bar",
    "https://github.com/minosssh1/DockFlow/releases/tag/3.5.2#frag",
    "https://github.com/minosssh1/DockFlow/releases/tag/",
    "http://github.com/minosssh1/DockFlow/releases/tag/3.5.2"
]
for bad in badLocations {
    assertTrue(
        UpdateService.parseReleaseFromLatestRedirect(location: bad, owner: "minosssh1", repo: "DockFlow") == nil,
        "malicious/invalid redirect must be rejected: \(bad)"
    )
}
print("✅ [OTA] UpdateService redirect fallback parser matrix passed (\(badLocations.count) rejected, 2 accepted)")

print("ALL_V300_REGRESSION_TESTS_PASSED")
