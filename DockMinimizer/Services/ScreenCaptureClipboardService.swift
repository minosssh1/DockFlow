import Cocoa
import CoreServices
import ImageIO
import UniformTypeIdentifiers
import os

/// Watches the macOS screenshot/screen-recording folder using kernel-level DispatchSource (0.0% idle CPU)
/// and automatically copies newly captured screenshots and screen recordings to the system clipboard.
final class ScreenCaptureClipboardService: ObservableObject {
    static let shared = ScreenCaptureClipboardService()

    private static let maxImageBytes: Int64 = 32 * 1024 * 1024          // 32 MB safety cap
    private static let maxVideoBytes: Int64 = 2 * 1024 * 1024 * 1024    // 2 GB safety cap

    private let enabledLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    @Published var isEnabled: Bool {
        didSet {
            enabledLock.withLock { $0 = isEnabled }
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
        let initialEnabled = defaults.bool(forKey: "autoClipboardScreenshotsEnabled")
        self.isEnabled = initialEnabled
        self.enabledLock.withLock { $0 = initialEnabled }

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
        guard enabledLock.withLock({ $0 }) else { return }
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
            guard let self, self.enabledLock.withLock({ $0 }) else { return }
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
                    guard let self, self.enabledLock.withLock({ $0 }) else { return }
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
        guard enabledLock.withLock({ $0 }) else { return }
        let currentFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? [])
        let added = currentFiles.subtracting(knownFiles)
        knownFiles = currentFiles

        guard !PauseManager.shared.isPausedNow else { return }

        for name in added {
            guard !name.hasPrefix(".") else { continue }
            let fileURL = dirURL.appendingPathComponent(name)
            let ext = fileURL.pathExtension.lowercased()
            guard imageExtensions.contains(ext) || videoExtensions.contains(ext) else { continue }
            // Always require screen-capture metadata verification (never trust filename prefix alone).
            scheduleStableCopy(for: fileURL, requireCaptureXattrVerification: true)
        }
    }

    private static func regularOwnedFileSize(atPath path: String) -> Int64? {
        var st = stat()
        guard lstat(path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid() else {
            return nil
        }
        return Int64(st.st_size)
    }

    static func hasScreenCaptureXattr(atPath path: String) -> Bool {
        return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private func isVerifiedScreenCapture(_ url: URL) -> Bool {
        guard Self.regularOwnedFileSize(atPath: url.path) != nil else {
            return false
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
        requireCaptureXattrVerification: Bool = true
    ) {
        let key = url.path
        pendingChecks[key]?.cancel()

        let isVideo = videoExtensions.contains(url.pathExtension.lowercased())
        let maxBytes = isVideo ? Self.maxVideoBytes : Self.maxImageBytes
        let pollInterval: TimeInterval = isVideo ? 0.50 : 0.25
        let maxAttempts = isVideo ? 7200 : 40

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.enabledLock.withLock({ $0 }), !PauseManager.shared.isPausedNow else {
                self.pendingChecks.removeValue(forKey: key)
                return
            }
            guard let size = Self.regularOwnedFileSize(atPath: key), size <= maxBytes else {
                self.pendingChecks.removeValue(forKey: key)
                return
            }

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
    /// Uses `O_NOFOLLOW | O_NONBLOCK`, `fstat` regular-file verification, and throwing `FileHandle` APIs.
    static func hasFinalizedMovieAtom(at url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 8,
              Int64(st.st_size) <= maxVideoBytes else {
            close(fd)
            return false
        }

        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            let fileSize = try handle.seekToEnd()
            var offset: UInt64 = 0

            for _ in 0..<32 {
                guard fileSize >= offset, fileSize - offset >= 8 else { break }
                try handle.seek(toOffset: offset)
                guard let header = try handle.read(upToCount: 8), header.count == 8 else { break }

                let rawSize = header.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                guard let boxType = String(data: header.subdata(in: 4..<8), encoding: .ascii) else { break }

                let boxSize: UInt64
                let minHeader: UInt64
                if rawSize == 1 {
                    guard fileSize - offset >= 16 else { break }
                    guard let extData = try handle.read(upToCount: 8), extData.count == 8 else { break }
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
        } catch {
            return false
        }

        return false
    }

    private static func readValidatedImageData(from url: URL, ext: String) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid(),
              st.st_size > 0,
              Int64(st.st_size) <= maxImageBytes else {
            return nil
        }

        let expectedSize = Int(st.st_size)
        var data = Data(count: expectedSize)
        let readOK: Bool = data.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            var totalRead = 0
            while totalRead < expectedSize {
                let n = read(fd, base.advanced(by: totalRead), expectedSize - totalRead)
                if n > 0 {
                    totalRead += n
                } else if n == 0 {
                    return totalRead > 0 && totalRead == expectedSize
                } else if errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
        guard readOK else { return nil }

        if ext == "pdf" {
            let magic = Data("%PDF-".utf8)
            return data.starts(with: magic) ? data : nil
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        return data
    }

    /// Builds a single `NSPasteboardItem` containing native encoded image bytes (no 60 MB Retina TIFF conversion)
    /// plus the file URL so pasting with Cmd+V never inserts duplicate items into Notes/Mail/Messages.
    static func writeSingleCaptureItem(to pasteboard: NSPasteboard, fileURL: URL, imageData: Data?, isVideo: Bool) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(fileURL.absoluteString, forType: .fileURL)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))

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
        // Read & validate image bytes safely via O_NOFOLLOW + fstat on the background queue.
        let imageData: Data?
        if isVideo {
            guard Self.regularOwnedFileSize(atPath: url.path) != nil else { return }
            imageData = nil
        } else {
            guard let validated = Self.readValidatedImageData(from: url, ext: ext) else {
                LogService.shared.log(level: .warning, category: "Clipboard", message: "Skipped invalid or unsafe capture file: \(url.lastPathComponent)")
                return
            }
            imageData = validated
        }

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
