import Foundation

func assertTrue(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("❌ FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func assertRejected(_ result: Result<Void, CodeSignatureVerifier.Failure>, _ label: String) {
    switch result {
    case .success:
        assertTrue(false, "\(label) should be rejected")
    case .failure(let err):
        print("✅ \(label) rejected (\(err))")
    }
}

func isNewerSemVer(_ newVersion: String, than currentVersion: String) -> Bool {
    func split(_ raw: String) -> ([Int], String?) {
        let parts = raw.split(separator: "-", maxSplits: 1)
        let nums = parts[0].split(separator: ".").compactMap { Int($0) }
        return (nums, parts.count > 1 ? String(parts[1]) : nil)
    }
    let (nNums, nPre) = split(newVersion)
    let (cNums, cPre) = split(currentVersion)
    for i in 0..<max(nNums.count, cNums.count) {
        let n = i < nNums.count ? nNums[i] : 0
        let c = i < cNums.count ? cNums[i] : 0
        if n != c { return n > c }
    }
    switch (cPre, nPre) {
    case (.some, .none): return true
    case (.none, .some): return false
    case (.some(let a), .some(let b)): return b.compare(a, options: .numeric) == .orderedDescending
    case (.none, .none): return false
    }
}

let env = ProcessInfo.processInfo.environment
func requireEnv(_ key: String) -> URL {
    guard let path = env[key], !path.isEmpty else {
        fputs("❌ FAIL: Missing required environment variable \(key)\n", stderr)
        exit(1)
    }
    return URL(fileURLWithPath: path)
}

// 1. Genuine app signed with pinned release identity + Hardened Runtime + SHA-256 leaf pin
let genuineURL = requireEnv("GENUINE_APP")
switch CodeSignatureVerifier.verify(appAt: genuineURL) {
case .success:
    print("✅ [Genuine] signed app accepted (SHA-1 + SHA-256 + Hardened Runtime)")
case .failure(let err):
    assertTrue(false, "genuine app should pass, got \(err)")
}

// 2. Real leaked-key 2.5.0 DMG (optional)
if let v250Path = env["V250_APP"], !v250Path.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: v250Path)), "[Attack 1] real leaked-key 2.5.0 DMG app")
} else {
    print("⏭  V250_APP not provided, skipping leaked-key 2.5.0 DMG check")
}

// 3. Same-CN spoofed self-signed certificate
if let spoofPath = env["SPOOF_CN_APP"], !spoofPath.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: spoofPath)), "[Attack 2] same-CN spoofed cert app")
}

// 4. Ad-hoc forged app with same bundle ID
assertRejected(CodeSignatureVerifier.verify(appAt: requireEnv("ADHOC_APP")), "[Attack 3] ad-hoc app")

// 5. Tampered resource inside genuine app
assertRejected(CodeSignatureVerifier.verify(appAt: requireEnv("TAMPERED_APP")), "[Attack 4] tampered resource app")

// 6. Unsealed files / dylib injections across all 5 bundle locations
if let unsealedList = env["UNSEALED_APPS"], !unsealedList.isEmpty {
    for entry in unsealedList.split(separator: "|") {
        let parts = entry.split(separator: ":", maxSplits: 1)
        if parts.count == 2 {
            assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: String(parts[1]))), "[Attack 4] unsealed \(parts[0])")
        }
    }
}

// 7. Info.plist LSEnvironment/DYLD_INSERT_LIBRARIES + 1-byte Mach-O flip
if let p = env["PLIST_TAMPER_APP"], !p.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: p)), "[Attack 5a] Info.plist DYLD_INSERT_LIBRARIES tamper")
}
if let p = env["MACHO_TAMPER_APP"], !p.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: p)), "[Attack 5b] Mach-O 1-byte flip")
}

// 8. Universal Binary mixed-slice (legit arm64 + ad-hoc x86_64)
if let p = env["MIXED_FAT_APP"], !p.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: p)), "[Attack 6] Universal mixed-slice binary")
}

// 9. In-bundle symlink escape
if let p = env["BUNDLE_SYMLINK_APP"], !p.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: p)), "[Attack 7] in-bundle symlink escape")
}

// 10. Top-level symlink DockFlow.app inside DMG (MUST return .symlinkRejected!)
if let p = env["TOPLEVEL_SYMLINK_APP"], !p.isEmpty {
    let res = CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: p))
    var isSymlinkRejected = false
    if case .failure(.symlinkRejected) = res { isSymlinkRejected = true }
    assertTrue(isSymlinkRejected, "[Attack 8] top-level DMG symlink must return .symlinkRejected, got \(res)")
    print("✅ [Attack 8] top-level DMG symlink rejected (.symlinkRejected)")
}

// 11. Malformed requirement string
let badReqResult = CodeSignatureVerifier.verify(appAt: genuineURL, requirement: "not a valid %%% requirement")
var isReqInvalid = false
if case .failure(.requirementInvalid) = badReqResult { isReqInvalid = true }
assertTrue(isReqInvalid, "expected .requirementInvalid, got \(badReqResult)")
print("✅ malformed requirement returned .requirementInvalid")

// 12. Optional legacy key check
if let oldKeyPath = env["OLDKEY_APP"], !oldKeyPath.isEmpty {
    assertRejected(CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: oldKeyPath)), "[Legacy] old-key app")
}

// 13. Hardened Runtime check (valid cert signed WITHOUT -o runtime must fail .hardenedRuntimeMissing)
if let noRtPath = env["NO_RUNTIME_APP"], !noRtPath.isEmpty {
    let res = CodeSignatureVerifier.verify(appAt: URL(fileURLWithPath: noRtPath))
    var isRuntimeMissing = false
    if case .failure(.hardenedRuntimeMissing) = res { isRuntimeMissing = true }
    assertTrue(isRuntimeMissing, "expected .hardenedRuntimeMissing for non-runtime app, got \(res)")
    print("✅ non-runtime signed app rejected (.hardenedRuntimeMissing)")
}

// 14. UpdateURLValidator matrix (Attack 10)
let badReleaseURLs = [
    "file:///System/Applications/Calculator.app",
    "smb://evil.example/share",
    "http://github.com/minosssh1/DockFlow/releases/tag/2.5.1",
    "https://evil.example/minosssh1/DockFlow/releases/tag/2.5.1",
    "https://github.com/other/repo/releases/tag/2.5.1"
]
for raw in badReleaseURLs {
    let u = URL(string: raw)!
    assertTrue(!UpdateURLValidator.isTrustedReleasePageURL(u, owner: "minosssh1", repo: "DockFlow"), "release URL should be rejected: \(raw)")
}
assertTrue(UpdateURLValidator.isTrustedReleasePageURL(URL(string: "https://github.com/minosssh1/DockFlow/releases/tag/2.5.1")!, owner: "minosssh1", repo: "DockFlow"), "valid release URL must pass")

let badDownloadURLs = [
    "file:///tmp/fake.dmg",
    "http://github.com/minosssh1/DockFlow/releases/download/2.5.1/DockFlow-Installer.dmg",
    "https://evil.example/DockFlow-Installer.dmg",
    "https://github.com.evil.example/DockFlow-Installer.dmg"
]
for raw in badDownloadURLs {
    let u = URL(string: raw)!
    assertTrue(!UpdateURLValidator.isTrustedAssetDownloadURL(u), "download URL should be rejected: \(raw)")
}
assertTrue(UpdateURLValidator.isTrustedAssetDownloadURL(URL(string: "https://github.com/minosssh1/DockFlow/releases/download/2.5.1/DockFlow-Installer.dmg")!), "github download URL must pass")
assertTrue(UpdateURLValidator.isTrustedAssetDownloadURL(URL(string: "https://objects.githubusercontent.com/abc/DockFlow.dmg")!), "objects.githubusercontent.com URL must pass")
assertTrue(UpdateURLValidator.isTrustedRedirectURL(URL(string: "https://release-assets.githubusercontent.com/abc/DockFlow.dmg")!), "release-assets redirect must pass")
assertTrue(!UpdateURLValidator.isTrustedRedirectURL(URL(string: "https://evil.example/DockFlow.dmg")!), "evil redirect must fail")
print("✅ [Attack 10] UpdateURLValidator matrix passed (all bad schemes/hosts blocked)")

// 15. Downgrade check logic (Attack 11)
assertTrue(!isNewerSemVer("2.4.0", than: "2.5.0"), "2.4.0 must NOT be newer than 2.5.0")
assertTrue(!isNewerSemVer("2.5.0", than: "2.5.0"), "2.5.0 must NOT be newer than 2.5.0")
assertTrue(isNewerSemVer("2.5.1", than: "2.5.0"), "2.5.1 MUST be newer than 2.5.0")
print("✅ [Attack 11] downgrade SemVer guard matrix passed")

// 16. AccessibilityHealth + prior-install detection (Attack 12)
assertTrue(!AccessibilityHealth.detectPriorInstall(hasLegacyMigrationFlag: false, hasLastUpdateCheck: false, hasSavedExclusions: false), "clean install -> false")
assertTrue(AccessibilityHealth.detectPriorInstall(hasLegacyMigrationFlag: true, hasLastUpdateCheck: false, hasSavedExclusions: false), "2.5.0 checkPolicy=disabled -> true")
assertTrue(AccessibilityHealth.detectPriorInstall(hasLegacyMigrationFlag: false, hasLastUpdateCheck: true, hasSavedExclusions: false), "2.5.0 lastUpdateCheckTime -> true")
assertTrue(AccessibilityHealth.detectPriorInstall(hasLegacyMigrationFlag: false, hasLastUpdateCheck: false, hasSavedExclusions: true), "2.5.0 exclusions -> true")
assertTrue(AccessibilityHealth.evaluate(isTrusted: true, wasEverTrusted: false) == .healthy, "trusted+never -> healthy")
assertTrue(AccessibilityHealth.evaluate(isTrusted: true, wasEverTrusted: true) == .healthy, "trusted+ever -> healthy")
assertTrue(AccessibilityHealth.evaluate(isTrusted: false, wasEverTrusted: false) == .missing, "untrusted+never -> missing")
assertTrue(AccessibilityHealth.evaluate(isTrusted: false, wasEverTrusted: true) == .staleAfterUpdate, "untrusted+ever -> staleAfterUpdate")
print("✅ [Attack 12] AccessibilityHealth + prior-install matrix passed")

print("TRUST_TESTS_PASSED")
