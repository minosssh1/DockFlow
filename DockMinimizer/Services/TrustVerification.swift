import Foundation
import CoreGraphics
import Security
import CryptoKit

/// Verifies that a macOS app bundle matches DockFlow's pinned release signing identity.
enum CodeSignatureVerifier {
    static let bundleIdentifier = "com.dockflow.app"
    static let trustedLeafCertificateSHA1 = "e543720516bf1b8d7c92135395e52cad22534e4c"
    static let trustedLeafCertificateSHA256 = "30bf7bf05383928280b8316d707c70da8bd36b4ccadd4ed177e354a6c9275e08"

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
    }

    static func verify(
        appAt url: URL,
        requirement: String = trustedReleaseRequirement,
        verifyPinnedLeafAndRuntime: Bool = true
    ) -> Result<Void, Failure> {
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
            SecCSFlags.noNetworkAccess.rawValue
        )
        let checkStatus = SecStaticCodeCheckValidity(code, flags, req)
        guard checkStatus == errSecSuccess else {
            return .failure(.signatureRejected(checkStatus))
        }

        if verifyPinnedLeafAndRuntime {
            var infoCF: CFDictionary?
            let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
            let infoStatus = SecCodeCopySigningInformation(code, infoFlags, &infoCF)
            guard infoStatus == errSecSuccess,
                  let info = infoCF as? [String: Any] else {
                return .failure(.signatureRejected(infoStatus))
            }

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
        }

        return .success(())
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

    static func isTrustedReleasePageURL(_ url: URL, owner: String, repo: String) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == allowedReleasePageHost else {
            return false
        }
        let expectedPrefix = "/\(owner)/\(repo)/".lowercased()
        let path = url.path.lowercased()
        return path.hasPrefix(expectedPrefix) || path == "/\(owner)/\(repo)".lowercased()
    }

    static func isTrustedAssetDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    static func isTrustedRedirectURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedDownloadHosts.contains(host) || host.hasSuffix(".githubusercontent.com")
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
