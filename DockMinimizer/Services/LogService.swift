import Cocoa
import os

/// Log severity levels for diagnostic output.
enum LogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

/// Thread-safe, asynchronous diagnostic logger with automatic file rotation.
final class LogService: ObservableObject {
    static let shared = LogService()

    private let logDirectory: URL
    private let logFileURL: URL
    private let maxLogFileSize: UInt64 = 256 * 1024 // 256 KB max
    private let ioQueue = DispatchQueue(label: "com.dockflow.app.logservice", qos: .utility)
    private let dateFormatter: DateFormatter
    private let enabledLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    @Published var loggingEnabled: Bool {
        didSet {
            enabledLock.withLock { $0 = loggingEnabled }
            UserDefaults.standard.set(loggingEnabled, forKey: "loggingEnabled")
            if loggingEnabled {
                log(category: "LogService", message: "Logging enabled")
            }
        }
    }

    private init() {
        let initialEnabled = UserDefaults.standard.bool(forKey: "loggingEnabled")
        self.loggingEnabled = initialEnabled
        self.enabledLock.withLock { $0 = initialEnabled }

        let logsBase = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs", isDirectory: true)
        logDirectory = logsBase.appendingPathComponent("DockFlow", isDirectory: true)
        logFileURL = logDirectory.appendingPathComponent("app.log")

        dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        ioQueue.async { [logDirectory, logFileURL, maxLogFileSize] in
            Self.ensureLogDirAndRotateIfNeeded(dir: logDirectory, fileURL: logFileURL, maxSize: maxLogFileSize)
        }
    }

    /// Synchronizes cached state after legacy defaults migration or external defaults updates.
    func reloadPreference() {
        let val = UserDefaults.standard.bool(forKey: "loggingEnabled")
        enabledLock.withLock { $0 = val }
        if Thread.isMainThread {
            if loggingEnabled != val { loggingEnabled = val }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.loggingEnabled != val { self.loggingEnabled = val }
            }
        }
    }

    private static func sanitize(_ text: String) -> String {
        let home = NSHomeDirectory()
        let redacted = home.isEmpty ? text : text.replacingOccurrences(of: home, with: "~")
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(redacted.unicodeScalars.count)
        for s in redacted.unicodeScalars {
            let v = s.value
            // Replace CR, LF, TAB, ESC, and C0/C1 control characters with spaces to prevent log/ANSI injection.
            if v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                scalars.append(" ")
            } else {
                scalars.append(s)
            }
        }
        return String(scalars)
    }

    private static func ensureSecureLogDir(_ dir: URL) -> Bool {
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR else { return false }
            _ = chmod(dir.path, 0o700)
            return true
        }
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
                return false
            }
            return true
        } catch {
            return false
        }
    }

    private static func ensureLogDirAndRotateIfNeeded(dir: URL, fileURL: URL, maxSize: UInt64) {
        guard ensureSecureLogDir(dir) else { return }

        var st = stat()
        guard lstat(fileURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              UInt64(st.st_size) > maxSize else {
            return
        }

        let backupURL = dir.appendingPathComponent("app.log.1")
        var backupSt = stat()
        if lstat(backupURL.path, &backupSt) == 0 {
            guard (backupSt.st_mode & S_IFMT) == S_IFREG else { return }
            _ = unlink(backupURL.path)
        }
        _ = rename(fileURL.path, backupURL.path)
    }

    private static func appendSecurely(data: Data, to fileURL: URL, dir: URL, maxSize: UInt64) {
        guard ensureSecureLogDir(dir) else { return }

        var fd = open(fileURL.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }

        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            return
        }
        _ = fchmod(fd, 0o600)

        if UInt64(st.st_size) > maxSize {
            close(fd)
            ensureLogDirAndRotateIfNeeded(dir: dir, fileURL: fileURL, maxSize: maxSize)
            fd = open(fileURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return }
        }
        defer { close(fd) }

        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < data.count {
                let n = write(fd, base.advanced(by: written), data.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    /// Appends a log line asynchronously on a serial utility queue without blocking callers.
    func log(level: LogLevel = .info, category: String, message: String) {
        let isEnabled = enabledLock.withLock { $0 }
        guard isEnabled else { return }

        let now = Date()
        let safeCategory = Self.sanitize(category)
        let safeMessage = Self.sanitize(message)
        ioQueue.async { [weak self] in
            guard let self else { return }
            let timestamp = self.dateFormatter.string(from: now)
            let logLine = "[\(timestamp)] [\(level.rawValue)] [\(safeCategory)] \(safeMessage)\n"
            guard let data = logLine.data(using: .utf8) else { return }

            Self.appendSecurely(data: data, to: self.logFileURL, dir: self.logDirectory, maxSize: self.maxLogFileSize)

            #if DEBUG
            print(logLine, terminator: "")
            #endif
        }
    }

    /// Opens the DockFlow log folder in Finder.
    func openLogFolder() {
        ioQueue.sync {
            _ = Self.ensureSecureLogDir(logDirectory)
        }
        NSWorkspace.shared.open(logDirectory)
    }
}
