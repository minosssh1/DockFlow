import Foundation
import CoreGraphics
import Security
import CryptoKit

/// Strict SemVer 2.0.0 parser and comparator (fail-closed on malformed inputs).
struct SemVer: Comparable, Equatable {
    enum PreReleaseIdentifier: Comparable, Equatable {
        case numeric(String)
        case alphanumeric(String)

        static func parse(_ raw: Substring) -> PreReleaseIdentifier? {
            guard !raw.isEmpty else { return nil }
            let scalars = Array(raw.unicodeScalars)
            guard scalars.allSatisfy({ s in
                let v = s.value
                return (v >= 48 && v <= 57)   // 0-9
                    || (v >= 65 && v <= 90)   // A-Z
                    || (v >= 97 && v <= 122)  // a-z
                    || v == 45                // -
            }) else {
                return nil
            }
            let isAllDigits = scalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
            if isAllDigits {
                if raw.count > 1 && raw.first == "0" {
                    return nil
                }
                return .numeric(String(raw))
            }
            return .alphanumeric(String(raw))
        }

        static func < (lhs: PreReleaseIdentifier, rhs: PreReleaseIdentifier) -> Bool {
            switch (lhs, rhs) {
            case (.numeric(let a), .numeric(let b)):
                if a.count != b.count { return a.count < b.count }
                return a < b
            case (.numeric, .alphanumeric):
                return true
            case (.alphanumeric, .numeric):
                return false
            case (.alphanumeric(let a), .alphanumeric(let b)):
                return a < b
            }
        }
    }

    let major: UInt64
    let minor: UInt64
    let patch: UInt64
    let preRelease: [PreReleaseIdentifier]

    init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == raw else { return nil }

        var body = Substring(trimmed)
        if body.hasPrefix("v") || body.hasPrefix("V") {
            body = body.dropFirst()
        }
        guard !body.isEmpty else { return nil }

        // Split off optional +build metadata and validate its character set.
        if let plusIdx = body.firstIndex(of: "+") {
            let build = body[body.index(after: plusIdx)...]
            guard !build.isEmpty else { return nil }
            let buildParts = build.split(separator: ".", omittingEmptySubsequences: false)
            for part in buildParts {
                guard !part.isEmpty,
                      part.unicodeScalars.allSatisfy({ s in
                          let v = s.value
                          return (v >= 48 && v <= 57)
                              || (v >= 65 && v <= 90)
                              || (v >= 97 && v <= 122)
                              || v == 45
                      }) else {
                    return nil
                }
            }
            body = body[..<plusIdx]
        }
        guard !body.isEmpty else { return nil }

        // Split optional -prerelease (first hyphen only).
        let coreSub: Substring
        let preIdentifiers: [PreReleaseIdentifier]
        if let dashIdx = body.firstIndex(of: "-") {
            coreSub = body[..<dashIdx]
            let preSub = body[body.index(after: dashIdx)...]
            guard !preSub.isEmpty else { return nil }
            let preParts = preSub.split(separator: ".", omittingEmptySubsequences: false)
            var parsedPre: [PreReleaseIdentifier] = []
            parsedPre.reserveCapacity(preParts.count)
            for part in preParts {
                guard let id = PreReleaseIdentifier.parse(part) else { return nil }
                parsedPre.append(id)
            }
            preIdentifiers = parsedPre
        } else {
            coreSub = body
            preIdentifiers = []
        }

        guard !coreSub.isEmpty else { return nil }
        let coreParts = coreSub.split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count >= 1 && coreParts.count <= 3 else { return nil }

        var nums: [UInt64] = []
        nums.reserveCapacity(3)
        for part in coreParts {
            guard !part.isEmpty,
                  part.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
                  !(part.count > 1 && part.first == "0"),
                  let value = UInt64(part) else {
                return nil
            }
            nums.append(value)
        }

        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
        self.preRelease = preIdentifiers
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.preRelease.isEmpty, rhs.preRelease.isEmpty) {
        case (true, true):
            return false
        case (false, true):
            return true
        case (true, false):
            return false
        case (false, false):
            let minCount = min(lhs.preRelease.count, rhs.preRelease.count)
            for i in 0..<minCount {
                if lhs.preRelease[i] != rhs.preRelease[i] {
                    return lhs.preRelease[i] < rhs.preRelease[i]
                }
            }
            return lhs.preRelease.count < rhs.preRelease.count
        }
    }

    /// Returns `true` strictly when both strings parse as valid SemVer 2.0.0 and `candidate > current`.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let candidateVersion = SemVer(parsing: candidate),
              let currentVersion = SemVer(parsing: current) else {
            return false
        }
        return candidateVersion > currentVersion
    }
}

/// Verifies that a macOS app bundle matches DockFlow's pinned release signing identity.
enum CodeSignatureVerifier {
    static let bundleIdentifier = "com.dockflow.app"
    static let trustedLeafCertificateSHA1 = "e543720516bf1b8d7c92135395e52cad22534e4c"
    static let trustedLeafCertificateSHA256 = "30bf7bf05383928280b8316d707c70da8bd36b4ccadd4ed177e354a6c9275e08"

    static let forbiddenEntitlements: [String] = [
        "com.apple.security.cs.allow-dyld-environment-variables",
        "com.apple.security.cs.disable-library-validation",
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.allow-unsigned-executable-memory",
        "com.apple.security.cs.disable-executable-page-protection",
        "com.apple.security.cs.allow-jit"
    ]

    static var trustedReleaseRequirement: String {
        "identifier \"\(bundleIdentifier)\" and certificate leaf = H\"\(trustedLeafCertificateSHA1)\""
    }

    enum Failure: Error, Equatable {
        case symlinkRejected
        case staticCodeUnavailable(OSStatus)
        case requirementInvalid(OSStatus)
        case signatureRejected(OSStatus)
        case leafCertificateMismatch
        case hardenedRuntimeMissing
        case unsafeEntitlements
        case bundleIdentifierMismatch
        case signedInfoUnavailable
    }

    static func verify(
        appAt url: URL,
        requirement: String = trustedReleaseRequirement,
        verifyPinnedLeafAndRuntime: Bool = true
    ) -> Result<Void, Failure> {
        verifyAndExtractSignedInfo(
            appAt: url,
            requirement: requirement,
            verifyPinnedLeafAndRuntime: verifyPinnedLeafAndRuntime
        ).map { _ in () }
    }

    /// Validates an app bundle against hardened `SecStaticCode` flags, pinned leaf certificate,
    /// Hardened Runtime, forbidden-entitlements policy, and returns the signed `Info.plist` dictionary.
    static func verifyAndExtractSignedInfo(
        appAt url: URL,
        requirement: String = trustedReleaseRequirement,
        verifyPinnedLeafAndRuntime: Bool = true
    ) -> Result<[String: Any], Failure> {
        // Never follow symlinks when validating an app bundle (prevents DMG symlink escape / TOCTOU).
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileType = attrs[.type] as? FileAttributeType,
              fileType == .typeDirectory else {
            return .failure(.symlinkRejected)
        }

        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return .failure(.staticCodeUnavailable(createStatus))
        }

        var secRequirement: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(requirement as CFString, SecCSFlags(), &secRequirement)
        guard reqStatus == errSecSuccess, let req = secRequirement else {
            return .failure(.requirementInvalid(reqStatus))
        }

        let flags = SecCSFlags(rawValue:
            kSecCSCheckAllArchitectures |
            kSecCSCheckNestedCode |
            kSecCSStrictValidate |
            kSecCSRestrictSymlinks |
            kSecCSRestrictToAppLike |
            kSecCSRestrictSidebandData |
            SecCSFlags.considerExpiration.rawValue |
            SecCSFlags.noNetworkAccess.rawValue
        )
        let checkStatus = SecStaticCodeCheckValidity(code, flags, req)
        guard checkStatus == errSecSuccess else {
            return .failure(.signatureRejected(checkStatus))
        }

        var infoCF: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        let infoStatus = SecCodeCopySigningInformation(code, infoFlags, &infoCF)
        guard infoStatus == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return .failure(.signedInfoUnavailable)
        }

        let signedPlist = info[kSecCodeInfoPList as String] as? [String: Any]

        if verifyPinnedLeafAndRuntime {
            let codeFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
            guard (codeFlags & SecCodeSignatureFlags.runtime.rawValue) != 0 else {
                return .failure(.hardenedRuntimeMissing)
            }

            guard let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
                  let leafCert = certs.first else {
                return .failure(.leafCertificateMismatch)
            }
            let certData = SecCertificateCopyData(leafCert) as Data
            let sha256Hex = SHA256.hash(data: certData).map { String(format: "%02x", $0) }.joined()
            guard sha256Hex == trustedLeafCertificateSHA256 else {
                return .failure(.leafCertificateMismatch)
            }

            if let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] {
                for key in forbiddenEntitlements {
                    if let val = entitlements[key] {
                        if (val as? Bool) == true || (val as? NSNumber)?.boolValue == true {
                            return .failure(.unsafeEntitlements)
                        }
                    }
                }
            }

            guard let plist = signedPlist,
                  let signedBundleID = plist["CFBundleIdentifier"] as? String,
                  signedBundleID == bundleIdentifier else {
                return .failure(.bundleIdentifierMismatch)
            }
            return .success(plist)
        }

        return .success(signedPlist ?? [:])
    }
}

/// Validates GitHub release page, asset download, and redirect URLs before opening or fetching.
enum UpdateURLValidator {
    static let allowedReleasePageHost = "github.com"
    static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    private static func hasForbiddenAuthority(_ url: URL) -> Bool {
        url.user != nil || url.password != nil || url.port != nil
    }

    private static func hasPathTraversal(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return true
        }
        let encoded = components.percentEncodedPath.lowercased()
        let decoded = url.path.lowercased()
        if encoded.contains("..") || encoded.contains("%2e") || encoded.contains("%2f") || encoded.contains("%5c") || encoded.contains("\\") {
            return true
        }
        if decoded.contains("..") || decoded.contains("\\") {
            return true
        }
        return false
    }

    static func isTrustedReleasePageURL(_ url: URL, owner: String, repo: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              !hasForbiddenAuthority(url),
              !hasPathTraversal(url),
              url.host?.lowercased() == allowedReleasePageHost else {
            return false
        }
        let expectedPrefix = "/\(owner)/\(repo)/".lowercased()
        let exactRepo = "/\(owner)/\(repo)".lowercased()
        let path = url.standardized.path.lowercased()
        return path.hasPrefix(expectedPrefix) || path == exactRepo
    }

    static func isTrustedAssetDownloadURL(_ url: URL, owner: String = "minosssh1", repo: String = "DockFlow") -> Bool {
        guard url.scheme?.lowercased() == "https",
              !hasForbiddenAuthority(url),
              !hasPathTraversal(url),
              let host = url.host?.lowercased(),
              allowedDownloadHosts.contains(host) else {
            return false
        }
        if host == "github.com" {
            let expectedPrefix = "/\(owner)/\(repo)/releases/download/".lowercased()
            return url.standardized.path.lowercased().hasPrefix(expectedPrefix)
        }
        return true
    }

    static func isTrustedRedirectURL(_ url: URL, owner: String = "minosssh1", repo: String = "DockFlow") -> Bool {
        isTrustedAssetDownloadURL(url, owner: owner, repo: repo)
    }
}

/// Classifies Accessibility TCC state so post-update stale entries show tailored recovery guidance.
enum AccessibilityHealth: Equatable {
    case healthy
    case missing
    case staleAfterUpdate

    /// Must be evaluated BEFORE `LegacyDefaultsMigrator.migrateIfNeeded()` sets `migratedFromLegacyBundle_v1`.
    static func detectPriorInstall(
        hasLegacyMigrationFlag: Bool,
        hasLastUpdateCheck: Bool,
        hasSavedExclusions: Bool
    ) -> Bool {
        hasLegacyMigrationFlag || hasLastUpdateCheck || hasSavedExclusions
    }

    static func evaluate(isTrusted: Bool, wasEverTrusted: Bool) -> AccessibilityHealth {
        if isTrusted {
            return .healthy
        }
        return wasEverTrusted ? .staleAfterUpdate : .missing
    }
}

/// Computes a safe on-screen frame for the floating menu-bar panel even when the status item
/// is hidden behind a MacBook notch or parked off-screen by Ice / Bartender / Hidden Bar.
enum FloatingPanelGeometry {
    static func computeFrame(
        panelWidth: CGFloat,
        height: CGFloat,
        verticalOffset: CGFloat,
        buttonFrame: NSRect?,
        buttonVisible: Bool,
        buttonScreenVisibleFrame: NSRect?,
        fallbackScreenVisibleFrame: NSRect,
        mouseLocation: NSPoint
    ) -> NSRect {
        let clampedHeight = max(260, min(height, max(260, fallbackScreenVisibleFrame.height - 24)))
        let hasValidButton: Bool
        if let bf = buttonFrame,
           buttonVisible,
           let screenVis = buttonScreenVisibleFrame,
           bf.width > 0, bf.height > 0,
           screenVis.insetBy(dx: -4, dy: -60).intersects(bf) {
            hasValidButton = true
        } else {
            hasValidButton = false
        }

        let visible: NSRect
        var originX: CGFloat
        let topAnchorY: CGFloat

        if hasValidButton, let bf = buttonFrame, let screenVis = buttonScreenVisibleFrame {
            visible = screenVis
            originX = bf.midX - panelWidth / 2.0
            topAnchorY = round(bf.minY - 6.0)
        } else {
            visible = fallbackScreenVisibleFrame
            if visible.contains(mouseLocation) {
                originX = mouseLocation.x - panelWidth / 2.0
            } else {
                originX = visible.midX - panelWidth / 2.0
            }
            topAnchorY = round(visible.maxY - 6.0)
        }

        let effectiveHeight = max(260, min(clampedHeight, max(260, visible.height - 16)))
        let minX = visible.minX + 10.0
        let maxX = max(minX, visible.maxX - panelWidth - 10.0)
        originX = min(max(originX, minX), maxX)

        let minY = visible.minY + 10.0
        let maxY = max(minY, visible.maxY - effectiveHeight - 6.0)
        let originY = min(max(topAnchorY - effectiveHeight + verticalOffset, minY), maxY)

        return NSRect(x: originX, y: originY, width: panelWidth, height: effectiveHeight)
    }
}
