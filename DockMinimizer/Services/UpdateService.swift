import Cocoa
import CryptoKit
import os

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
    private let legacyETagKey = "lastUpdateETag"
    private let legacyCachedReleaseKey = "lastUpdateCachedReleaseData"
    private let etagCacheLock = OSAllocatedUnfairLock<(etag: String?, release: GitHubRelease?)>(initialState: (nil, nil))

    private init() {
        // Purge any legacy unauthenticated ETag cache persisted in UserDefaults.
        UserDefaults.standard.removeObject(forKey: legacyETagKey)
        UserDefaults.standard.removeObject(forKey: legacyCachedReleaseKey)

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

    /// Verifies that a path refers to a non-symlink regular file.
    private static func isRegularNonSymlinkFile(atPath path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    /// Creates a private 0700 staging subdirectory inside the user's Caches folder, rejecting symlinks.
    static func createPrivateStagingDirectory() -> URL? {
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let fm = FileManager.default
        let appCacheDir = cachesDir.appendingPathComponent("com.dockflow.app", isDirectory: true)
        let updatesDir = appCacheDir.appendingPathComponent("Updates", isDirectory: true)
        let stageDir = updatesDir.appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            for component in [appCacheDir, updatesDir, stageDir] {
                var st = stat()
                if lstat(component.path, &st) == 0 {
                    guard (st.st_mode & S_IFMT) == S_IFDIR else {
                        return nil
                    }
                    _ = chmod(component.path, 0o700)
                } else {
                    try fm.createDirectory(
                        at: component,
                        withIntermediateDirectories: true,
                        attributes: [.posixPermissions: 0o700]
                    )
                    guard lstat(component.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
                        return nil
                    }
                }
            }
            return stageDir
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
                   UpdateURLValidator.isTrustedAssetDownloadURL(dmgCandidate, owner: githubOwner, repo: githubRepo) {
                    foundDmgURL = dmgCandidate
                    let exactShaName = "\(dmgAsset.name).sha256"
                    if let shaAsset = assets.first(where: { $0.name == exactShaName }) ?? assets.first(where: { $0.name.hasSuffix(".sha256") }),
                       let shaCandidate = URL(string: shaAsset.browserDownloadUrl),
                       UpdateURLValidator.isTrustedAssetDownloadURL(shaCandidate, owner: githubOwner, repo: githubRepo) {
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

    /// Downloads the release `.sha256` file (bounded to 4 KB) and verifies the downloaded DMG digest before mounting.
    func verifyDMGChecksum(dmgURL: URL, sha256URL: URL?) async throws {
        guard let sha256URL else {
            throw UpdateError.checksumMissing
        }
        guard UpdateURLValidator.isTrustedAssetDownloadURL(sha256URL, owner: githubOwner, repo: githubRepo) else {
            throw UpdateError.untrustedURL
        }
        guard Self.isRegularNonSymlinkFile(atPath: dmgURL.path) else {
            throw UpdateError.stagingDirectoryError
        }

        let guardDelegate = UpdateRedirectGuardDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        let guardedSession = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
        defer { guardedSession.finishTasksAndInvalidate() }

        let maxShaBytes = 4096
        var request = URLRequest(url: sha256URL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        let (byteStream, response) = try await guardedSession.bytes(for: request)
        guard let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200 else {
            throw UpdateError.checksumMissing
        }
        if httpResp.expectedContentLength > Int64(maxShaBytes) {
            throw UpdateError.invalidResponse
        }

        var shaData = Data()
        shaData.reserveCapacity(128)
        for try await byte in byteStream {
            if shaData.count >= maxShaBytes {
                throw UpdateError.invalidResponse
            }
            shaData.append(byte)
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

    /// Mounts the downloaded DMG once read-only, verifies the embedded app against the pinned release certificate
    /// and signed `Info.plist` (enforcing strictly newer SemVer when supplied), stages a verified copy inside
    /// `<stageDir>/verified/DockFlow.app`, detaches the DMG immediately, and re-verifies the staged copy.
    func verifyDMGSignature(dmgURL: URL, minimumNewerThan currentVersion: String? = nil) async throws -> URL {
        guard Self.isRegularNonSymlinkFile(atPath: dmgURL.path) else {
            throw UpdateError.stagingDirectoryError
        }

        let stageDir = dmgURL.deletingLastPathComponent()
        let mountDir = stageDir.appendingPathComponent("preflight-mount")
        let verifiedParentDir = stageDir.appendingPathComponent("verified", isDirectory: true)
        let verifiedAppURL = verifiedParentDir.appendingPathComponent("DockFlow.app", isDirectory: true)
        let attachProcess = Process()
        let versionChecker = self

        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let fm = FileManager.default

                try? fm.removeItem(at: mountDir)
                try? fm.removeItem(at: verifiedParentDir)
                try fm.createDirectory(at: mountDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try fm.createDirectory(at: verifiedParentDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

                var detached = false
                var attachDevEntry: String?
                let detachImage: () -> Void = {
                    guard !detached else { return }
                    detached = true
                    let target = attachDevEntry ?? mountDir.path
                    let detach = Process()
                    detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                    detach.arguments = ["detach", target, "-force"]
                    detach.standardInput = FileHandle.nullDevice
                    detach.standardOutput = FileHandle.nullDevice
                    detach.standardError = FileHandle.nullDevice
                    try? detach.run()
                    detach.waitUntilExit()
                    try? fm.removeItem(at: mountDir)
                }

                defer {
                    detachImage()
                }

                try Task.checkCancellation()
                let attachPipe = Pipe()
                attachProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                attachProcess.arguments = [
                    "attach", "-plist",
                    "-nobrowse", "-readonly", "-noautoopen", "-noautoopenro",
                    "-owners", "off",
                    "-mountpoint", mountDir.path,
                    "--", dmgURL.path
                ]
                attachProcess.standardInput = FileHandle.nullDevice
                attachProcess.standardOutput = attachPipe
                attachProcess.standardError = FileHandle.nullDevice
                do {
                    try attachProcess.run()
                } catch {
                    try Task.checkCancellation()
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight hdiutil attach failed to launch: \(error.localizedDescription)")
                    throw UpdateError.signatureUntrusted
                }
                let plistData = attachPipe.fileHandleForReading.readDataToEndOfFile()
                attachProcess.waitUntilExit()

                if let plistObj = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
                   let entities = plistObj["system-entities"] as? [[String: Any]] {
                    for entity in entities {
                        if let dev = entity["dev-entry"] as? String, dev.hasPrefix("/dev/disk") {
                            attachDevEntry = dev
                            break
                        }
                    }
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
                      appURL.resolvingSymlinksInPath().path == mountDir.resolvingSymlinksInPath().appendingPathComponent("DockFlow.app").path else {
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG missing valid non-symlink DockFlow.app bundle")
                    throw UpdateError.signatureUntrusted
                }

                // Cryptographically verify bundle and extract signed Info.plist BEFORE touching Bundle(url:).
                let signedPlist: [String: Any]
                switch CodeSignatureVerifier.verifyAndExtractSignedInfo(appAt: appURL) {
                case .success(let plist):
                    signedPlist = plist
                    LogService.shared.log(category: "UpdateService", message: "Preflight DMG signature verified against pinned release certificate")
                case .failure(let failure):
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG signature rejected: \(failure)")
                    throw UpdateError.signatureUntrusted
                }

                if let currentVersion {
                    guard let dmgVersion = signedPlist["CFBundleShortVersionString"] as? String,
                          versionChecker.isNewerVersion(dmgVersion, than: currentVersion) else {
                        LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG rejected: embedded version is not newer than \(currentVersion)")
                        throw UpdateError.downgradeRejected
                    }
                }

                // Stage the verified bundle once so updater.sh never re-mounts the untrusted DMG.
                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = [appURL.path, verifiedAppURL.path]
                ditto.standardInput = FileHandle.nullDevice
                ditto.standardOutput = FileHandle.nullDevice
                ditto.standardError = FileHandle.nullDevice
                do {
                    try ditto.run()
                    ditto.waitUntilExit()
                } catch {
                    throw UpdateError.stagingDirectoryError
                }
                guard ditto.terminationStatus == 0 else {
                    throw UpdateError.stagingDirectoryError
                }

                // Detach DMG immediately after staging.
                detachImage()

                // Re-verify the staged copy before trusting its executable metadata or handing it to updater.sh.
                let stagedSignedPlist: [String: Any]
                switch CodeSignatureVerifier.verifyAndExtractSignedInfo(appAt: verifiedAppURL) {
                case .success(let plist):
                    stagedSignedPlist = plist
                case .failure(let failure):
                    try? fm.removeItem(at: verifiedParentDir)
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Staged app re-verification failed: \(failure)")
                    throw UpdateError.signatureUntrusted
                }

                guard let stagedBundle = Bundle(url: verifiedAppURL),
                      stagedBundle.bundleIdentifier == CodeSignatureVerifier.bundleIdentifier else {
                    try? fm.removeItem(at: verifiedParentDir)
                    throw UpdateError.signatureUntrusted
                }

                // Ensure the verified staged app contains a slice for the current CPU architecture (arm64 or x86_64).
                let archs = stagedBundle.executableArchitectures ?? []
                #if arch(arm64)
                let requiredArch: NSNumber? = NSNumber(value: NSBundleExecutableArchitectureARM64)
                #elseif arch(x86_64)
                let requiredArch: NSNumber? = NSNumber(value: NSBundleExecutableArchitectureX86_64)
                #else
                let requiredArch: NSNumber? = nil
                #endif
                if let requiredArch, !archs.contains(requiredArch) {
                    try? fm.removeItem(at: verifiedParentDir)
                    LogService.shared.log(level: .error, category: "UpdateService", message: "Preflight DMG missing slice for current CPU architecture")
                    throw UpdateError.incompatibleArchitecture
                }

                if let currentVersion {
                    guard let stagedVersion = stagedSignedPlist["CFBundleShortVersionString"] as? String,
                          versionChecker.isNewerVersion(stagedVersion, than: currentVersion) else {
                        try? fm.removeItem(at: verifiedParentDir)
                        throw UpdateError.downgradeRejected
                    }
                }

                return verifiedAppURL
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

    /// Resolves a writable non-symlink `.app` target path before launching the updater helper.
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

        guard candidate.hasSuffix(".app") else {
            throw UpdateError.installLocationNotWritable
        }

        let fm = FileManager.default
        let resolvedCandidate = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
        let parentDir = (resolvedCandidate as NSString).deletingLastPathComponent
        guard fm.isWritableFile(atPath: parentDir) else {
            throw UpdateError.installLocationNotWritable
        }
        if fm.fileExists(atPath: candidate) {
            guard let attrs = try? fm.attributesOfItem(atPath: candidate),
                  let fileType = attrs[.type] as? FileAttributeType,
                  fileType == .typeDirectory,
                  fm.isWritableFile(atPath: candidate) else {
                throw UpdateError.installLocationNotWritable
            }
        }
        return candidate
    }

    /// Installs the already-mounted & pre-verified `DockFlow.app` copy onto a writable target path
    /// without re-mounting the DMG (eliminating double-mount TOCTOU).
    func applyUpdateAndRestart(verifiedAppURL: URL) throws {
        let targetAppPath = try Self.resolveWritableInstallTarget()
        let fm = FileManager.default

        guard let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw UpdateError.stagingDirectoryError
        }
        let expectedRoot = cachesDir
            .appendingPathComponent("com.dockflow.app", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
            .resolvingSymlinksInPath()

        let resolvedVerified = verifiedAppURL.resolvingSymlinksInPath()
        let verifiedParentDir = verifiedAppURL.deletingLastPathComponent()
        let stageDirURL = verifiedParentDir.deletingLastPathComponent()
        let resolvedStageDir = stageDirURL.resolvingSymlinksInPath()

        guard resolvedStageDir.path.hasPrefix(expectedRoot.path + "/"),
              resolvedVerified.path == resolvedStageDir.appendingPathComponent("verified/DockFlow.app").path else {
            throw UpdateError.stagingDirectoryError
        }
        guard let appAttrs = try? fm.attributesOfItem(atPath: verifiedAppURL.path),
              (appAttrs[.type] as? FileAttributeType) == .typeDirectory else {
            throw UpdateError.stagingDirectoryError
        }

        let scriptURL = stageDirURL.appendingPathComponent("updater.sh")
        let expectedLeafSHA256 = CodeSignatureVerifier.trustedLeafCertificateSHA256

        let scriptContent = """
        #!/bin/bash
        umask 077
        set -euo pipefail
        export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

        VERIFIED_APP="$1"
        CALLER_PID="$2"
        TARGET_APP="$3"
        STAGE_DIR="$4"
        BACKUP_APP="$STAGE_DIR/DockFlow.app.bak"
        EXPECTED_SHA256="\(expectedLeafSHA256)"
        TARGET_STAGE_DIR=""
        STAGED_NEW=""

        LOG_DIR="$HOME/Library/Logs/DockFlow"
        LOG_FILE="$LOG_DIR/updater.log"
        if [ ! -L "$LOG_DIR" ]; then
            /bin/mkdir -p -m 700 "$LOG_DIR" 2>/dev/null || true
            if [ -d "$LOG_DIR" ] && [ ! -L "$LOG_DIR" ] && [ ! -L "$LOG_FILE" ]; then
                if [ -f "$LOG_FILE" ] && [ "$(/usr/bin/stat -f%z "$LOG_FILE" 2>/dev/null || echo 0)" -gt 131072 ]; then
                    : > "$LOG_FILE"
                fi
                exec >>"$LOG_FILE" 2>&1
            else
                exec >/dev/null 2>&1
            fi
        else
            exec >/dev/null 2>&1
        fi
        echo "[$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')] Starting update for $TARGET_APP"

        verify_bundle() {
            local APP_PATH="$1"
            if [ -L "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
                echo "ERROR: bundle missing or symlink: $APP_PATH"
                return 1
            fi
            if ! /usr/bin/codesign --verify --deep --strict --all-architectures -R='\(CodeSignatureVerifier.trustedReleaseRequirement)' "$APP_PATH"; then
                echo "ERROR: codesign pinned requirement verification failed for $APP_PATH"
                return 1
            fi
            local SIGN_INFO
            SIGN_INFO="$(/usr/bin/codesign -dvvv "$APP_PATH" 2>&1)"
            if ! echo "$SIGN_INFO" | /usr/bin/grep -qE 'flags=.*\\(runtime\\)'; then
                echo "ERROR: Hardened Runtime missing on $APP_PATH"
                return 1
            fi
            local CERT_DIR
            CERT_DIR="$(/usr/bin/mktemp -d "$STAGE_DIR/cert-check.XXXXXX")"
            /bin/chmod 700 "$CERT_DIR"
            /usr/bin/codesign --display --extract-certificates="$CERT_DIR/cert-" "$APP_PATH" >/dev/null 2>&1 || {
                /bin/rm -rf "$CERT_DIR"
                echo "ERROR: failed to extract certificate chain"
                return 1
            }
            local LEAF_SHA256=""
            if [ -f "$CERT_DIR/cert-0" ]; then
                LEAF_SHA256="$(/usr/bin/openssl x509 -inform DER -in "$CERT_DIR/cert-0" -noout -fingerprint -sha256 | /usr/bin/sed 's/.*=//; s/://g' | /usr/bin/tr 'A-F' 'a-f')"
            fi
            /bin/rm -rf "$CERT_DIR"
            if [ "$LEAF_SHA256" != "$EXPECTED_SHA256" ]; then
                echo "ERROR: leaf SHA-256 mismatch (got $LEAF_SHA256)"
                return 1
            fi
            return 0
        }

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
            [ -n "$TARGET_STAGE_DIR" ] && /bin/rm -rf "$TARGET_STAGE_DIR" >/dev/null 2>&1 || true
            /bin/rm -rf "$STAGE_DIR" >/dev/null 2>&1 || true
        }
        trap cleanup EXIT

        REAL_STAGE="$(/bin/realpath "$STAGE_DIR")"
        REAL_VERIFIED="$(/bin/realpath "$VERIFIED_APP")"
        if [ "$REAL_VERIFIED" != "$REAL_STAGE/verified/DockFlow.app" ]; then
            echo "ERROR: Verified app escaped staging directory"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        if ! verify_bundle "$VERIFIED_APP"; then
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        # Stage on the target filesystem inside a randomized 0700 directory so no predictable path exists.
        TARGET_PARENT="$(/usr/bin/dirname "$TARGET_APP")"
        TARGET_STAGE_DIR="$(/usr/bin/mktemp -d "$TARGET_PARENT/.DockFlow-stage.XXXXXX")"
        /bin/chmod 700 "$TARGET_STAGE_DIR"
        STAGED_NEW="$TARGET_STAGE_DIR/DockFlow.app"

        if ! /usr/bin/ditto "$VERIFIED_APP" "$STAGED_NEW"; then
            echo "ERROR: ditto failed staging $STAGED_NEW"
            [ -d "$TARGET_APP" ] && /usr/bin/open "$TARGET_APP" || true
            exit 1
        fi

        # Re-verify the staged copy immediately before swapping into place.
        if ! verify_bundle "$STAGED_NEW"; then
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
            guard chmod(scriptURL.path, 0o700) == 0 else {
                throw UpdateError.stagingDirectoryError
            }

            let currentPID = String(ProcessInfo.processInfo.processIdentifier)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [scriptURL.path, verifiedAppURL.path, currentPID, targetAppPath, stageDirURL.path]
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
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        request.setValue("DockFlow/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let cached = etagCacheLock.withLock { $0 }
        if let etag = cached.etag, cached.release != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let apiDelegate = APIRedirectGuardDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: apiDelegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }

        if httpResponse.statusCode == 304, let cachedRelease = cached.release {
            return cachedRelease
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
            etagCacheLock.withLock {
                $0.etag = etag
                $0.release = decoded
            }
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

    /// Strict SemVer 2.0.0 comparison delegating to shared `SemVer.isNewer`.
    func isNewerVersion(_ newVersion: String, than currentVersion: String) -> Bool {
        SemVer.isNewer(newVersion, than: currentVersion)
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

/// Restricts GitHub API metadata redirects strictly to `https://api.github.com`.
private final class APIRedirectGuardDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              targetURL.scheme?.lowercased() == "https",
              targetURL.user == nil,
              targetURL.password == nil,
              targetURL.port == nil,
              targetURL.host?.lowercased() == "api.github.com" else {
            LogService.shared.log(level: .error, category: "UpdateService", message: "Blocked untrusted API redirect during update check")
            completionHandler(nil)
            return
        }
        completionHandler(request)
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
