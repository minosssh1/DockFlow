import Cocoa
import CryptoKit

/// Automatic update check interval policy.
enum UpdateCheckPolicy: String, CaseIterable {
    case onStartup = "onStartup"
    case daily = "daily"
    case weekly = "weekly"
    case disabled = "disabled"

    var displayName: String {
        switch self {
        case .onStartup: return L10n.updatePolicyOnStartup
        case .daily: return L10n.updatePolicyDaily
        case .weekly: return L10n.updatePolicyWeekly
        case .disabled: return L10n.updatePolicyDisabled
        }
    }

    var checkInterval: TimeInterval? {
        switch self {
        case .onStartup: return nil
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        case .disabled: return nil
        }
    }
}

struct GitHubAsset: Codable {
    let name: String
    let browserDownloadUrl: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadUrl = "browser_download_url"
    }
}

struct GitHubRelease: Codable {
    let tagName: String
    let htmlUrl: String
    let assets: [GitHubAsset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case assets
    }
}

/// Checks GitHub Releases for updates and verifies SHA-256 + code signature before installation.
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    @Published var isChecking = false
    @Published var updateAvailable = false
    @Published var latestVersion: String?
    @Published var releaseURL: URL?
    @Published var downloadURL: URL?
    @Published var sha256URL: URL?
    @Published var errorMessage: String?

    @Published var checkPolicy: UpdateCheckPolicy {
        didSet {
            UserDefaults.standard.set(checkPolicy.rawValue, forKey: checkPolicyKey)
        }
    }

    let currentVersion: String

    private let githubOwner = "minosssh1"
    private let githubRepo = "DockFlow"

    private var apiURL: URL {
        URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest")!
    }

    private let lastCheckKey = "lastUpdateCheckTime"
    private let checkPolicyKey = "updateCheckPolicy"
    private let etagKey = "lastUpdateETag"
    private let cachedReleaseKey = "lastUpdateCachedReleaseData"

    private init() {
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            currentVersion = version
        } else {
            currentVersion = "3.5.2"
        }

        if let savedPolicy = UserDefaults.standard.string(forKey: checkPolicyKey),
           let policy = UpdateCheckPolicy(rawValue: savedPolicy) {
            checkPolicy = policy
        } else {
            checkPolicy = .onStartup
        }
    }

    func reloadPreference() {
        if let savedPolicy = UserDefaults.standard.string(forKey: checkPolicyKey),
           let policy = UpdateCheckPolicy(rawValue: savedPolicy),
           checkPolicy != policy {
            checkPolicy = policy
        }
    }

    /// Creates a private 0700 staging subdirectory inside the user's Caches folder.
    static func createPrivateStagingDirectory() -> URL? {
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = cachesDir
            .appendingPathComponent("com.dockflow.app", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            return dir
        } catch {
            return nil
        }
    }

    /// Checks GitHub Releases API for a newer version.
    func checkForUpdates(force: Bool = false) async {
        let alreadyChecking = await MainActor.run { () -> Bool in
            if self.isChecking { return true }
            return false
        }
        if alreadyChecking { return }

        if !force {
            if checkPolicy == .disabled {
                LogService.shared.log(category: "UpdateService", message: "Update check skipped (disabled)")
                return
            }
            if !shouldCheckForUpdates() {
                LogService.shared.log(category: "UpdateService", message: "Update check skipped (within interval)")
                return
            }
        }

        await MainActor.run {
            isChecking = true
            errorMessage = nil
        }

        LogService.shared.log(category: "UpdateService", message: "Checking updates, current: \(currentVersion)")

        do {
            let release = try await fetchLatestRelease()
            let latestRaw = release.tagName
            let latestClean = latestRaw.hasPrefix("v") ? String(latestRaw.dropFirst()) : latestRaw
            let hasUpdate = isNewerVersion(latestClean, than: currentVersion)

            var foundDmgURL: URL?
            var foundShaURL: URL?
            if let assets = release.assets {
                if let dmgAsset = assets.first(where: { $0.name.hasSuffix(".dmg") }),
                   let dmgCandidate = URL(string: dmgAsset.browserDownloadUrl),
                   UpdateURLValidator.isTrustedAssetDownloadURL(dmgCandidate) {
                    foundDmgURL = dmgCandidate
                    let exactShaName = "\(dmgAsset.name).sha256"
                    if let shaAsset = assets.first(where: { $0.name == exactShaName }) ?? assets.first(where: { $0.name.hasSuffix(".sha256") }),
                       let shaCandidate = URL(string: shaAsset.browserDownloadUrl),
                       UpdateURLValidator.isTrustedAssetDownloadURL(shaCandidate) {
                        foundShaURL = shaCandidate
                    }
                }
            }

            let validatedReleaseURL: URL? = {
                guard let candidate = URL(string: release.htmlUrl),
                      UpdateURLValidator.isTrustedReleasePageURL(candidate, owner: githubOwner, repo: githubRepo) else {
                    return nil
                }
                return candidate
            }()

            let finalDmgURL = foundDmgURL
            let finalShaURL = foundShaURL

            await MainActor.run {
                self.latestVersion = latestClean
                self.updateAvailable = hasUpdate
                self.releaseURL = validatedReleaseURL
                self.downloadURL = finalDmgURL
                self.sha256URL = finalShaURL
                self.isChecking = false
                UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            }

            LogService.shared.log(category: "UpdateService", message: "Check complete: latest=\(latestClean), available=\(hasUpdate)")
        } catch {
            await MainActor.run {
                self.isChecking = false
                self.errorMessage = error.localizedDescription
            }
            LogService.shared.log(level: .error, category: "UpdateService", message: "Update check failed: \(error.localizedDescription)")
        }
    }

    /// Downloads the release `.sha256` file and verifies the downloaded DMG digest before mounting.
    func verifyDMGChecksum(dmgURL: URL, sha256URL: URL?) async throws {
        guard let sha256URL else {
            throw UpdateError.checksumMissing
        }
        guard UpdateURLValidator.isTrustedAssetDownloadURL(sha256URL) else {
            throw UpdateError.untrustedURL
        }

        let guardDelegate = UpdateRedirectGuardDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        let guardedSession = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
        defer { guardedSession.finishTasksAndInvalidate() }

        var request = URLRequest(url: sha256URL)
        request.timeoutInterval = 30
        let (shaData, response) = try await guardedSession.data(for: request)
        guard let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200 else {
            throw UpdateError.checksumMissing
        }

        guard let shaText = String(data: shaData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let expectedHex = shaText.split(whereSeparator: { $0.isWhitespace }).first?.lowercased(),
              expectedHex.count == 64,
              expectedHex.allSatisfy(\.isHexDigit) else {
            throw UpdateError.checksumMissing
        }

        let dmgData = try Data(contentsOf: dmgURL, options: .mappedIfSafe)
        let digest = SHA256.hash(data: dmgData)
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()

        guard actualHex == expectedHex else {
            throw UpdateError.checksumMismatch
        }
    }

    /// Mounts the downloaded DMG read-only and verifies the embedded app against the pinned release certificate
    /// and (when supplied) enforces strictly newer `CFBundleShortVersionString` to block downgrade attacks.
    func verifyDMGSignature(dmgURL: URL, minimumNewerThan currentVersion: String? = nil) async throws {
        let stageDir = dmgURL.deletingLastPathComponent()
        let mountDir = stageDir.appendingPathComponent("preflight-mount")
        let attachProcess = Process()
        let versionChecker = self

        try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let fm = FileManager.default

                try? fm.removeItem(at: mountDir)
                try fm.createDirectory(at: mountDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

                defer {
                    // Always attempt detach even if attach was terminated right after kernel mount.
                    let detach = Process()
                    detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                    detach.arguments = ["detach", mountDir.path, "-force"]
                    detach.standardInput = FileHandle.nullDevice
                    detach.standardOutput = FileHandle.nullDevice
                    detach.standardError = FileHandle.nullDevice
                    try? detach.run()
                    detach.waitUntilExit()
                    try? fm.removeItem(at: mountDir)
                }

                try Task.checkCancellation()
                attachProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                attachProcess.arguments = [
                    "attach", dmgURL.path,
                    "-nobrowse", "-readonly", "-noautoopen", "-noautoopenro",
                    "-owners", "off",
                    "-mountpoint", mountDir.path
                ]
                attachProcess.standardInput = FileHandle.nullDevice
                attachProcess.standardOutput = FileHandle.nullDevice
                attachProcess.standardError = FileHandle.nullDevice
                do {
                    try attachProcess.run()
                    attachProcess.waitUntilExit()
                } catch {
                    try Task.checkCancellation()
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight hdiutil attach failed to launch: \(error.localizedDescription)")
                    throw UpdateError.signatureUntrusted
                }

                if attachProcess.terminationStatus != 0 {
                    try Task.checkCancellation()
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight hdiutil attach exited with status \(attachProcess.terminationStatus)")
                    throw UpdateError.signatureUntrusted
                }

                try Task.checkCancellation()
                let appURL = mountDir.appendingPathComponent("DockFlow.app")
                guard let attrs = try? fm.attributesOfItem(atPath: appURL.path),
                      let fileType = attrs[.type] as? FileAttributeType,
                      fileType == .typeDirectory,
                      appURL.resolvingSymlinksInPath().path == mountDir.resolvingSymlinksInPath().appendingPathComponent("DockFlow.app").path,
                      let bundle = Bundle(url: appURL),
                      bundle.bundleIdentifier == CodeSignatureVerifier.bundleIdentifier else {
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG missing valid non-symlink DockFlow.app bundle")
                    throw UpdateError.signatureUntrusted
                }

                switch CodeSignatureVerifier.verify(appAt: appURL) {
                case .success:
                    LogService.shared.log(category: "UpdateService", message: "Preflight DMG signature verified against pinned release certificate")
                case .failure(let failure):
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG signature rejected: \(failure)")
                    throw UpdateError.signatureUntrusted
                }

                // Ensure the downloaded app contains a slice for the current CPU architecture (arm64 or x86_64).
                let archs = bundle.executableArchitectures ?? []
                #if arch(arm64)
                let requiredArch: NSNumber? = NSNumber(value: NSBundleExecutableArchitectureARM64)
                #elseif arch(x86_64)
                let requiredArch: NSNumber? = NSNumber(value: NSBundleExecutableArchitectureX86_64)
                #else
                let requiredArch: NSNumber? = nil
                #endif
                if let requiredArch, !archs.contains(requiredArch) {
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG missing slice for current CPU architecture")
                    throw UpdateError.incompatibleArchitecture
                }

                if let currentVersion {
                    guard let dmgVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
                          versionChecker.isNewerVersion(dmgVersion, than: currentVersion) else {
                        LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG rejected: embedded version is not newer than \(currentVersion)")
                        throw UpdateError.downgradeRejected
                    }
                }
            }.value
        } onCancel: {
            if attachProcess.isRunning {
                attachProcess.terminate()
            }
        }
    }

    func openReleasePage() {
        if let url = releaseURL,
           UpdateURLValidator.isTrustedReleasePageURL(url, owner: githubOwner, repo: githubRepo) {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Resolves a writable `.app` target path before launching the updater helper.
    static func resolveWritableInstallTarget(
        bundlePath: String = Bundle.main.bundlePath,
        applicationsDir: String = "/Applications"
    ) throws -> String {
        let candidate: String
        if bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/") {
            candidate = (applicationsDir as NSString).appendingPathComponent("DockFlow.app")
        } else {
            candidate = bundlePath
        }

        let fm = FileManager.default
        let parentDir = (candidate as NSString).deletingLastPathComponent
        guard fm.isWritableFile(atPath: parentDir) else {
            throw UpdateError.installLocationNotWritable
        }
        if fm.fileExists(atPath: candidate), !fm.isWritableFile(atPath: candidate) {
            throw UpdateError.installLocationNotWritable
        }
        return candidate
    }

    /// Installs the verified DMG onto a writable target path using a private 0700 staging directory.
    func applyUpdateAndRestart(dmgPath: String) throws {
        let targetAppPath = try Self.resolveWritableInstallTarget()
        let dmgURL = URL(fileURLWithPath: dmgPath)
        let stageDirURL = dmgURL.deletingLastPathComponent()

        if let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let expectedRoot = cachesDir
                .appendingPathComponent("com.dockflow.app", isDirectory: true)
                .appendingPathComponent("Updates", isDirectory: true)
                .standardizedFileURL
            guard stageDirURL.standardizedFileURL.path.hasPrefix(expectedRoot.path + "/") else {
                throw UpdateError.stagingDirectoryError
            }
        }

        let scriptURL = stageDirURL.appendingPathComponent("updater.sh")

        let scriptContent = """
        #!/bin/bash
        set -euo pipefail
        export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

        DMG_PATH="$1"
        CALLER_PID="$2"
        TARGET_APP="$3"
        STAGE_DIR="$4"
        MOUNT_DIR="$STAGE_DIR/mount"
        BACKUP_APP="$STAGE_DIR/DockFlow.app.bak"
        STAGED_NEW="${TARGET_APP}.new.$$"

        LOG_DIR="$HOME/Library/Logs/DockFlow"
        mkdir -p -m 700 "$LOG_DIR"
        LOG_FILE="$LOG_DIR/updater.log"
        if [ -f "$LOG_FILE" ] && [ "$(/usr/bin/stat -f%z "$LOG_FILE" 2>/dev/null || echo 0)" -gt 131072 ]; then
            : > "$LOG_FILE"
        fi
        exec >>"$LOG_FILE" 2>&1
        echo "[$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')] Starting update for $TARGET_APP"

        # Bounded wait (max 10s) for caller process exit; abort instead of overwriting a live process.
        if [ -n "$CALLER_PID" ]; then
            WAIT_COUNT=0
            while /bin/kill -0 "$CALLER_PID" 2>/dev/null; do
                /bin/sleep 0.2
                WAIT_COUNT=$((WAIT_COUNT + 1))
                if [ "$WAIT_COUNT" -ge 50 ]; then
                    echo "ERROR: Caller PID $CALLER_PID did not exit within 10s; aborting update."
                    exit 1
                fi
            done
        fi

        cleanup() {
            /usr/bin/hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
            /bin/rm -rf "$STAGED_NEW" >/dev/null 2>&1 || true
            /bin/rm -rf "$STAGE_DIR" >/dev/null 2>&1 || true
        }
        trap cleanup EXIT

        /usr/bin/hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
        /bin/mkdir -p -m 700 "$MOUNT_DIR"
        /usr/bin/hdiutil attach "$DMG_PATH" -nobrowse -readonly -noautoopen -noautoopenro -owners off -mountpoint "$MOUNT_DIR" </dev/null

        NEW_APP="$MOUNT_DIR/DockFlow.app"
        if [ -L "$NEW_APP" ] || [ ! -d "$NEW_APP" ]; then
            echo "ERROR: DockFlow.app is missing or a symlink"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi
        REAL_MOUNT="$(/bin/realpath "$MOUNT_DIR")"
        REAL_APP="$(/bin/realpath "$NEW_APP")"
        if [ "$REAL_APP" != "$REAL_MOUNT/DockFlow.app" ]; then
            echo "ERROR: DockFlow.app escaped mountpoint"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        # Verify code signature integrity against the pinned release certificate before replacing
        if ! /usr/bin/codesign --verify --deep --strict --all-architectures -R='\(CodeSignatureVerifier.trustedReleaseRequirement)' "$NEW_APP"; then
            echo "ERROR: codesign pinned requirement verification failed"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        # Stage on the target filesystem first so we never delete TARGET_APP before copy succeeds.
        /bin/rm -rf "$STAGED_NEW"
        if ! /usr/bin/ditto "$NEW_APP" "$STAGED_NEW"; then
            echo "ERROR: ditto failed staging $STAGED_NEW"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        /bin/rm -rf "$BACKUP_APP"
        if [ -d "$TARGET_APP" ]; then
            /bin/mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if ! /bin/mv "$STAGED_NEW" "$TARGET_APP"; then
            echo "ERROR: atomic swap failed; restoring backup"
            if [ -d "$BACKUP_APP" ]; then
                /bin/mv "$BACKUP_APP" "$TARGET_APP" || true
            fi
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        /bin/rm -rf "$BACKUP_APP"
        echo "[$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')] Update succeeded, relaunching"
        /usr/bin/open "$TARGET_APP"
        """

        do {
            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            _ = chmod(scriptURL.path, 0o700)

            let currentPID = String(ProcessInfo.processInfo.processIdentifier)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [scriptURL.path, dmgPath, currentPID, targetAppPath, stageDirURL.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            NSApplication.shared.terminate(nil)
        } catch {
            LogService.shared.log(level: .error, category: "UpdateService", message: "Failed to launch updater script: \(error.localizedDescription)")
            throw error
        }
    }

    // MARK: - Private Helpers

    private func shouldCheckForUpdates() -> Bool {
        if checkPolicy == .onStartup {
            return true
        }
        guard let interval = checkPolicy.checkInterval else {
            return false
        }
        guard let lastCheck = UserDefaults.standard.object(forKey: lastCheckKey) as? Date else {
            return true
        }
        return Date().timeIntervalSince(lastCheck) >= interval
    }

    private func fetchLatestRelease() async throws -> GitHubRelease {
        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        request.setValue("DockFlow/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let cachedData = UserDefaults.standard.data(forKey: cachedReleaseKey)
        if let etag = UserDefaults.standard.string(forKey: etagKey), cachedData != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }

        if httpResponse.statusCode == 304, let cachedData {
            if let decoded = try? JSONDecoder().decode(GitHubRelease.self, from: cachedData) {
                return decoded
            }
            UserDefaults.standard.removeObject(forKey: etagKey)
            UserDefaults.standard.removeObject(forKey: cachedReleaseKey)
            throw UpdateError.decodingError
        }

        if httpResponse.statusCode == 403 || httpResponse.statusCode == 429 {
            LogService.shared.log(level: .warning, category: "UpdateService", message: "GitHub API rate-limited (HTTP \(httpResponse.statusCode)), falling back to releases/latest redirect")
            return try await fetchLatestReleaseViaRedirect()
        }

        guard httpResponse.statusCode == 200 else {
            throw UpdateError.httpError(statusCode: httpResponse.statusCode)
        }

        let decoded = try JSONDecoder().decode(GitHubRelease.self, from: data)
        if let etag = httpResponse.value(forHTTPHeaderField: "ETag") {
            UserDefaults.standard.set(etag, forKey: etagKey)
            UserDefaults.standard.set(data, forKey: cachedReleaseKey)
        }
        return decoded
    }

    private func fetchLatestReleaseViaRedirect() async throws -> GitHubRelease {
        guard let latestURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases/latest") else {
            throw UpdateError.invalidResponse
        }
        var request = URLRequest(url: latestURL)
        request.httpMethod = "HEAD"
        request.setValue("DockFlow/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let delegate = NoRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              [301, 302, 303, 307, 308].contains(httpResponse.statusCode),
              let location = httpResponse.value(forHTTPHeaderField: "Location"),
              let release = Self.parseReleaseFromLatestRedirect(location: location, owner: githubOwner, repo: githubRepo) else {
            throw UpdateError.invalidResponse
        }
        return release
    }

    /// Parses a GitHub `/releases/latest` redirect `Location` header into a minimal verified `GitHubRelease`.
    static func parseReleaseFromLatestRedirect(location: String, owner: String, repo: String) -> GitHubRelease? {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let resolved = URL(string: trimmed, relativeTo: URL(string: "https://github.com"))?.absoluteURL,
              resolved.query == nil,
              resolved.fragment == nil,
              UpdateURLValidator.isTrustedReleasePageURL(resolved, owner: owner, repo: repo) else {
            return nil
        }

        let tagPrefix = "/\(owner)/\(repo)/releases/tag/"
        guard resolved.path.lowercased().hasPrefix(tagPrefix.lowercased()) else {
            return nil
        }

        let rawTag = String(resolved.path.dropFirst(tagPrefix.count))
        guard !rawTag.isEmpty,
              !rawTag.contains("/"),
              !rawTag.contains(".."),
              rawTag.unicodeScalars.allSatisfy({ s in
                  let v = s.value
                  return (v >= 48 && v <= 57)   // 0-9
                      || (v >= 65 && v <= 90)   // A-Z
                      || (v >= 97 && v <= 122)  // a-z
                      || v == 46 || v == 95 || v == 43 || v == 45 // . _ + -
              }) else {
            return nil
        }

        let releasePage = "https://github.com/\(owner)/\(repo)/releases/tag/\(rawTag)"
        let dmgURL = "https://github.com/\(owner)/\(repo)/releases/download/\(rawTag)/DockFlow-Installer.dmg"
        let shaURL = "https://github.com/\(owner)/\(repo)/releases/download/\(rawTag)/DockFlow-Installer.dmg.sha256"

        return GitHubRelease(
            tagName: rawTag,
            htmlUrl: releasePage,
            assets: [
                GitHubAsset(name: "DockFlow-Installer.dmg", browserDownloadUrl: dmgURL),
                GitHubAsset(name: "DockFlow-Installer.dmg.sha256", browserDownloadUrl: shaURL)
            ]
        )
    }

    /// SemVer comparison supporting pre-release tags (e.g., `1.0.6-beta.1` < `1.0.6`).
    func isNewerVersion(_ newVersion: String, than currentVersion: String) -> Bool {
        func splitVersion(_ raw: String) -> (nums: [Int], pre: String?) {
            let parts = raw.split(separator: "-", maxSplits: 1)
            let core = String(parts[0])
            let pre = parts.count > 1 ? String(parts[1]) : nil
            let nums = core.split(separator: ".").compactMap { Int($0) }
            return (nums, pre)
        }

        let newV = splitVersion(newVersion)
        let curV = splitVersion(currentVersion)
        let maxCount = max(newV.nums.count, curV.nums.count)

        for i in 0..<maxCount {
            let n = i < newV.nums.count ? newV.nums[i] : 0
            let c = i < curV.nums.count ? curV.nums[i] : 0
            if n > c { return true }
            if n < c { return false }
        }

        // Core numbers are equal: stable release (pre == nil) is newer than pre-release
        switch (curV.pre, newV.pre) {
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.some(let curPre), .some(let newPre)):
            return newPre.compare(curPre, options: .numeric) == .orderedDescending
        case (.none, .none):
            return false
        }
    }
}

enum UpdateError: LocalizedError {
    case invalidResponse
    case httpError(statusCode: Int)
    case decodingError
    case stagingDirectoryError
    case checksumMissing
    case checksumMismatch
    case signatureUntrusted
    case downgradeRejected
    case untrustedURL
    case incompatibleArchitecture
    case installLocationNotWritable

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid server response"
        case .httpError(let statusCode):
            return "HTTP error: \(statusCode)"
        case .decodingError:
            return "Failed to parse update information"
        case .stagingDirectoryError:
            return "Failed to create secure staging directory"
        case .checksumMissing:
            return L10n.updateChecksumMissingError
        case .checksumMismatch:
            return L10n.updateChecksumMismatchError
        case .signatureUntrusted:
            return L10n.updateSignatureUntrustedError
        case .downgradeRejected:
            return L10n.updateDowngradeRejectedError
        case .untrustedURL:
            return L10n.updateUntrustedURLError
        case .incompatibleArchitecture:
            return L10n.updateIncompatibleArchError
        case .installLocationNotWritable:
            return L10n.updateLocationNotWritableError
        }
    }
}

/// Refuses automatic redirects so `/releases/latest` returns its `302 Location` header without fetching HTML.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Blocks non-HTTPS or off-origin HTTP redirects when fetching update checksums/metadata.
final class UpdateRedirectGuardDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url, UpdateURLValidator.isTrustedRedirectURL(targetURL) else {
            LogService.shared.log(level: .error, category: "UpdateService", message: "Blocked untrusted redirect during update fetch")
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
