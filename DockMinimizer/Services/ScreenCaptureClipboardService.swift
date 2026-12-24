import Cocoa
import Foundation
import CoreServices
import UniformTypeIdentifiers

/// Watches the macOS screenshot/screen-recording folder using kernel-level DispatchSource (0.0% idle CPU)
/// and automatically copies newly captured screenshots and screen recordings to the system clipboard.
final class ScreenCaptureClipboardService: ObservableObject {
    static let shared = ScreenCaptureClipboardService()

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "autoClipboardScreenshotsEnabled")
            if isEnabled {
                start()
            } else {
                stop()
            }
        }
    }

    private let queue = DispatchQueue(label: "com.dockflow.screencapture.clipboard", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var watchedDirectoryURL: URL?
    private var knownFiles: Set<String> = []
    private var pendingChecks: [String: DispatchWorkItem] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []

    private let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "bmp", "pdf"]
    private let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    private let capturePrefixes: [String] = [
        "Screenshot",
        "Screen Shot",
        "Screen Recording",
        "Снимок экрана",
        "Запись экрана",
        "Знімок екрана",
        "Запис екрана",
        "截屏",
        "录屏",
        "截圖",
        "螢幕錄影",
        "Bildschirmfoto",
        "Bildschirmaufnahme",
        "Capture d’écran",
        "Capture d'écran",
        "Enregistrement de l’écran",
        "Captura de pantalla",
        "Grabación de pantalla",
        "Istantanea",
        "Registrazione schermo",
        "スクリーンショット",
        "画面収録",
        "스크린샷",
        "화면 기록",
        "Zrzut ekranu",
        "Nagranie z ekranu",
        "Captura de Tela",
        "Gravação de Tela",
        "Ekran Resmi",
        "Ekran Kaydı"
    ]

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "autoClipboardScreenshotsEnabled") == nil {
            defaults.set(true, forKey: "autoClipboardScreenshotsEnabled")
        }
        self.isEnabled = defaults.bool(forKey: "autoClipboardScreenshotsEnabled")

        let wsCenter = NSWorkspace.shared.notificationCenter
        let screenshotBundleIDs: Set<String> = ["com.apple.screencaptureui", "com.apple.Screenshot"]
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bid = app.bundleIdentifier,
                      screenshotBundleIDs.contains(bid) else {
                    return
                }
                self?.refreshWatchedDirectoryIfNeeded()
            }
            workspaceObservers.append(obs)
        }
    }

    deinit {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
    }

    func start() {
        guard isEnabled else { return }
        queue.async { [weak self] in
            self?.setupWatcher()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.teardownWatcher()
        }
    }

    func refreshWatchedDirectoryIfNeeded() {
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            let targetDir = self.captureDirectoryURL().standardizedFileURL
            if self.source == nil || self.watchedDirectoryURL != targetDir {
                self.setupWatcher()
            }
        }
    }

    private func captureDirectoryURL() -> URL {
        let customPath = (CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String)
            ?? UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        if let customPath, !customPath.isEmpty {
            let expanded = (customPath as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private func setupWatcher() {
        teardownWatcher()

        let dirURL = captureDirectoryURL().standardizedFileURL
        knownFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? [])

        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else {
            LogService.shared.log(level: .warning, category: "Clipboard", message: "Unable to open capture directory: \(dirURL.path)")
            return
        }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: queue
        )
        src.setEventHandler { [weak self, weak src] in
            guard let self else { return }
            let flags = src?.data ?? []
            if flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke) {
                self.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.isEnabled else { return }
                    self.setupWatcher()
                }
            } else {
                self.handleDirectoryChange(in: dirURL)
            }
        }
        src.setCancelHandler {
            close(fd)
        }
        watchedDirectoryURL = dirURL
        source = src
        src.resume()
        LogService.shared.log(level: .info, category: "Clipboard", message: "Watching screen captures in \(dirURL.path)")
    }

    private func teardownWatcher() {
        pendingChecks.values.forEach { $0.cancel() }
        pendingChecks.removeAll()
        watchedDirectoryURL = nil
        source?.cancel()
        source = nil
    }

    private func handleDirectoryChange(in dirURL: URL) {
        guard isEnabled else { return }
        let currentFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? [])
        let added = currentFiles.subtracting(knownFiles)
        knownFiles = currentFiles

        guard !PauseManager.shared.isPausedNow else { return }

        for name in added {
            guard !name.hasPrefix(".") else { continue }
            let fileURL = dirURL.appendingPathComponent(name)
            let ext = fileURL.pathExtension.lowercased()
            guard imageExtensions.contains(ext) || videoExtensions.contains(ext) else { continue }
            let matchedByPrefix = matchesKnownOrCustomPrefix(fileURL.lastPathComponent)
            // Never permanently drop unknown prefixes on creation: defer xattr check until file stabilizes.
            scheduleStableCopy(for: fileURL, requireCaptureXattrVerification: !matchedByPrefix)
        }
    }

    private func customCapturePrefix() -> String? {
        let raw = (CFPreferencesCopyAppValue("name" as CFString, "com.apple.screencapture" as CFString) as? String)
            ?? UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "name")
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return raw
    }

    private func matchesKnownOrCustomPrefix(_ filename: String) -> Bool {
        if let custom = customCapturePrefix(), filename.hasPrefix(custom) {
            return true
        }
        return capturePrefixes.contains(where: { filename.hasPrefix($0) })
    }

    static func hasScreenCaptureXattr(atPath path: String) -> Bool {
        return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
    }

    private func isVerifiedScreenCapture(_ url: URL) -> Bool {
        if matchesKnownOrCustomPrefix(url.lastPathComponent) {
            return true
        }
        if Self.hasScreenCaptureXattr(atPath: url.path) {
            return true
        }
        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
           let isCapture = MDItemCopyAttribute(mdItem, "kMDItemIsScreenCapture" as CFString) as? Bool,
           isCapture {
            return true
        }
        return false
    }

    private func scheduleStableCopy(
        for url: URL,
        previousSize: Int64 = -1,
        stableCount: Int = 0,
        attempt: Int = 0,
        requireCaptureXattrVerification: Bool = false
    ) {
        let key = url.path
        pendingChecks[key]?.cancel()

        let isVideo = videoExtensions.contains(url.pathExtension.lowercased())
        let pollInterval: TimeInterval = isVideo ? 0.50 : 0.25
        let maxAttempts = isVideo ? 7200 : 40

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.isEnabled, !PauseManager.shared.isPausedNow else {
                self.pendingChecks.removeValue(forKey: key)
                return
            }
            guard FileManager.default.fileExists(atPath: key) else {
                self.pendingChecks.removeValue(forKey: key)
                return
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: key)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            if size > 0 && size == previousSize {
                let nextStable = stableCount + 1
                // Videos MUST have a finalized `moov` atom (never copy mid-recording partial files after 4s).
                let ready = isVideo
                    ? (Self.hasFinalizedMovieAtom(at: url) && nextStable >= 1)
                    : true
                if ready {
                    if requireCaptureXattrVerification && !self.isVerifiedScreenCapture(url) {
                        // Give Spotlight / macOS up to ~1s to flush the screen-capture xattr before discarding.
                        if nextStable < 4 && attempt < maxAttempts {
                            self.scheduleStableCopy(
                                for: url,
                                previousSize: size,
                                stableCount: nextStable,
                                attempt: attempt + 1,
                                requireCaptureXattrVerification: true
                            )
                        } else {
                            self.pendingChecks.removeValue(forKey: key)
                        }
                        return
                    }
                    self.pendingChecks.removeValue(forKey: key)
                    self.copyCaptureToClipboard(url: url)
                } else if attempt < maxAttempts {
                    self.scheduleStableCopy(
                        for: url,
                        previousSize: size,
                        stableCount: nextStable,
                        attempt: attempt + 1,
                        requireCaptureXattrVerification: requireCaptureXattrVerification
                    )
                } else {
                    self.pendingChecks.removeValue(forKey: key)
                }
            } else if attempt < maxAttempts {
                self.scheduleStableCopy(
                    for: url,
                    previousSize: size,
                    stableCount: 0,
                    attempt: attempt + 1,
                    requireCaptureXattrVerification: requireCaptureXattrVerification
                )
            } else {
                self.pendingChecks.removeValue(forKey: key)
            }
        }

        pendingChecks[key] = work
        queue.asyncAfter(deadline: .now() + pollInterval, execute: work)
    }

    /// Checks whether an ISO-BMFF / QuickTime `.mov`/`.mp4` container has written a complete top-level `moov` box.
    static func hasFinalizedMovieAtom(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }

        let fileSize = handle.seekToEndOfFile()
        var offset: UInt64 = 0

        for _ in 0..<32 {
            guard fileSize >= offset, fileSize - offset >= 8 else { break }
            handle.seek(toFileOffset: offset)
            let header = handle.readData(ofLength: 8)
            guard header.count == 8 else { break }

            let rawSize = header.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard let boxType = String(data: header.subdata(in: 4..<8), encoding: .ascii) else { break }

            let boxSize: UInt64
            let minHeader: UInt64
            if rawSize == 1 {
                guard fileSize - offset >= 16 else { break }
                let extData = handle.readData(ofLength: 8)
                guard extData.count == 8 else { break }
                boxSize = extData.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                minHeader = 16
            } else if rawSize == 0 {
                boxSize = fileSize - offset
                minHeader = 8
            } else {
                boxSize = UInt64(rawSize)
                minHeader = 8
            }

            guard boxSize >= minHeader, fileSize - offset >= boxSize else { break }
            if boxType == "moov" {
                return true
            }
            offset += boxSize
        }

        return false
    }

    /// Builds a single `NSPasteboardItem` containing native encoded image bytes (no 60 MB Retina TIFF conversion)
    /// plus the file URL so pasting with Cmd+V never inserts duplicate items into Notes/Mail/Messages.
    static func writeSingleCaptureItem(to pasteboard: NSPasteboard, fileURL: URL, imageData: Data?, isVideo: Bool) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(fileURL.absoluteString, forType: .fileURL)

        if !isVideo, let imageData {
            let ext = fileURL.pathExtension.lowercased()
            let utType: UTType = (ext == "png") ? .png : (UTType(filenameExtension: ext) ?? .png)
            item.setData(imageData, forType: NSPasteboard.PasteboardType(utType.identifier))
        }

        pasteboard.writeObjects([item])
    }

    private func copyCaptureToClipboard(url: URL) {
        let ext = url.pathExtension.lowercased()
        let isVideo = videoExtensions.contains(ext)
        // Read encoded image bytes on the background queue to avoid blocking CGEventTap/Main Thread.
        let imageData: Data? = isVideo ? nil : try? Data(contentsOf: url, options: .mappedIfSafe)

        DispatchQueue.main.async {
            Self.writeSingleCaptureItem(
                to: NSPasteboard.general,
                fileURL: url,
                imageData: imageData,
                isVideo: isVideo
            )
            if isVideo {
                LogService.shared.log(level: .info, category: "Clipboard", message: "Copied screen recording to clipboard: \(url.lastPathComponent)")
            } else {
                LogService.shared.log(level: .info, category: "Clipboard", message: "Copied screenshot to clipboard (single item): \(url.lastPathComponent)")
            }
        }
    }
}
