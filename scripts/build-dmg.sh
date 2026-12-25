#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$DIR")"
VOL_NAME="DockFlow"
WORK_DIR="$(mktemp -d)"
chmod 700 "$WORK_DIR"
RW_DMG="$WORK_DIR/DockFlow-rw.dmg"
OUT_DIR="${2:-${HOME}/Desktop}"
mkdir -p "$OUT_DIR"
MOUNT_DIR="$WORK_DIR/mnt"
BUNDLE_STAGE="$WORK_DIR/DockFlow-build.app"
BUNDLE_ID="com.dockflow.app"

SIGN_DIR="${DOCKFLOW_SIGNING_DIR:-$HOME/.dockflow-signing}"
KC="$SIGN_DIR/dockflow-signing.keychain-db"
WORK_KC="$WORK_DIR/dockflow-signing.keychain-db"
CERT_FILE="$SIGN_DIR/dockflow-release-2026.crt"
KEYCHAIN_PW_FILE="$SIGN_DIR/keychain-password"
OLD_KEYCHAINS=()
DID_MODIFY_KEYCHAINS=0
UNLOCKED_KC=0

cleanup() {
    hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
    if [ "$UNLOCKED_KC" -eq 1 ] && [ -f "$WORK_KC" ]; then
        security lock-keychain "$WORK_KC" >/dev/null 2>&1 || true
    fi
    if [ "$DID_MODIFY_KEYCHAINS" -eq 1 ] && [ "${#OLD_KEYCHAINS[@]}" -gt 0 ]; then
        security list-keychains -d user -s "${OLD_KEYCHAINS[@]}" >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT INT TERM

if [ -f "$KC" ]; then
    FINAL_DMG="${OUT_DIR}/DockFlow-Installer.dmg"
elif [ "${ALLOW_ADHOC:-0}" = "1" ]; then
    FINAL_DMG="${OUT_DIR}/DockFlow-AdHoc-DEV.dmg"
else
    FINAL_DMG="${OUT_DIR}/DockFlow-Installer.dmg"
fi
FINAL_SHA="${FINAL_DMG}.sha256"

APP_SRC="${1:-}"
if [ -z "$APP_SRC" ]; then
    echo "0. Compiling Universal 2 DockFlow.app (arm64 + x86_64, macOS 14.0+)..."
    rm -rf "$BUNDLE_STAGE"
    mkdir -p "$BUNDLE_STAGE/Contents/MacOS" "$BUNDLE_STAGE/Contents/Resources"

    SWIFT_FILES=(
        "$PROJECT_DIR/DockMinimizer/L10n.swift"
        "$PROJECT_DIR/DockMinimizer/Services/LogService.swift"
        "$PROJECT_DIR/DockMinimizer/Services/HapticFeedbackService.swift"
        "$PROJECT_DIR/DockMinimizer/Services/PauseManager.swift"
        "$PROJECT_DIR/DockMinimizer/Services/AppExclusionManager.swift"
        "$PROJECT_DIR/DockMinimizer/Services/WindowClassifier.swift"
        "$PROJECT_DIR/DockMinimizer/Services/DockGeometryService.swift"
        "$PROJECT_DIR/DockMinimizer/Services/WindowMinimizer.swift"
        "$PROJECT_DIR/DockMinimizer/Services/AutoQuitter.swift"
        "$PROJECT_DIR/DockMinimizer/Services/ScreenCaptureClipboardService.swift"
        "$PROJECT_DIR/DockMinimizer/Services/TrustVerification.swift"
        "$PROJECT_DIR/DockMinimizer/Services/UpdateService.swift"
        "$PROJECT_DIR/DockMinimizer/Services/DockMonitor.swift"
        "$PROJECT_DIR/DockMinimizer/Views/UpdateWindow.swift"
        "$PROJECT_DIR/DockMinimizer/AppDelegate.swift"
        "$PROJECT_DIR/DockMinimizer/DockMinimizerApp.swift"
    )

    ARM64_BIN="$WORK_DIR/DockFlow-arm64"
    X86_BIN="$WORK_DIR/DockFlow-x86_64"

    swiftc "${SWIFT_FILES[@]}" \
        -o "$ARM64_BIN" \
        -parse-as-library \
        -target arm64-apple-macos14.0 \
        -O

    swiftc "${SWIFT_FILES[@]}" \
        -o "$X86_BIN" \
        -parse-as-library \
        -target x86_64-apple-macos14.0 \
        -O

    /usr/bin/lipo -create "$ARM64_BIN" "$X86_BIN" -output "$BUNDLE_STAGE/Contents/MacOS/DockFlow"
    BUILT_ARCHS="$(/usr/bin/lipo -archs "$BUNDLE_STAGE/Contents/MacOS/DockFlow")"
    echo "   Universal binary architectures: $BUILT_ARCHS"
    if ! grep -q "arm64" <<< "$BUILT_ARCHS" || ! grep -q "x86_64" <<< "$BUILT_ARCHS"; then
        echo "❌ ERROR: Expected Universal 2 binary (arm64 + x86_64), got: $BUILT_ARCHS" >&2
        exit 1
    fi

    cp "$PROJECT_DIR/DockMinimizer/Info.plist" "$BUNDLE_STAGE/Contents/Info.plist"
    cp -R "$PROJECT_DIR/DockMinimizer/Resources/"* "$BUNDLE_STAGE/Contents/Resources/"
    APP_SRC="$BUNDLE_STAGE"
else
    echo "0. Copying external app bundle ($APP_SRC) into private staging directory..."
    rm -rf "$BUNDLE_STAGE"
    /usr/bin/ditto "$APP_SRC" "$BUNDLE_STAGE"
    APP_SRC="$BUNDLE_STAGE"
fi

# Clean up any previous artifacts
rm -f "$RW_DMG" "$FINAL_DMG" "$FINAL_SHA"

echo "1. Signing app bundle ($APP_SRC)..."
RELEASE_REQ=""
if [ -f "$KC" ]; then
    if [ ! -f "$CERT_FILE" ] || [ ! -f "$KEYCHAIN_PW_FILE" ]; then
        echo "❌ ERROR: Signing directory $SIGN_DIR is missing certificate or keychain password." >&2
        exit 1
    fi
    # Enforce strict private POSIX permissions on signing directory, keychain, and password file.
    SIGN_DIR_PERM="$(/usr/bin/stat -f '%Lp' "$SIGN_DIR")"
    KC_PERM="$(/usr/bin/stat -f '%Lp' "$KC")"
    PW_PERM="$(/usr/bin/stat -f '%Lp' "$KEYCHAIN_PW_FILE")"
    if [ "$SIGN_DIR_PERM" != "700" ] || [ "$KC_PERM" != "600" ] || [ "$PW_PERM" != "600" ]; then
        echo "❌ ERROR: Insecure permissions on signing material (dir=$SIGN_DIR_PERM, kc=$KC_PERM, pw=$PW_PERM; expected 700/600/600)." >&2
        exit 1
    fi
    REPO_CERT="$PROJECT_DIR/scripts/certs/dockflow-release-2026.crt"
    if [ ! -f "$REPO_CERT" ] || ! cmp -s "$CERT_FILE" "$REPO_CERT"; then
        echo "❌ ERROR: $CERT_FILE does not match committed $REPO_CERT." >&2
        exit 1
    fi
    LEAF_SHA1=$(/usr/bin/openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' | tr 'A-F' 'a-f')
    LEAF_SHA256=$(/usr/bin/openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha256 | sed 's/.*=//; s/://g' | tr 'A-F' 'a-f')
    if [[ ! "$LEAF_SHA1" =~ ^[0-9a-f]{40}$ ]] || [[ ! "$LEAF_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
        echo "❌ ERROR: Invalid certificate fingerprint (sha1=$LEAF_SHA1, sha256=$LEAF_SHA256)" >&2
        exit 1
    fi
    LEAF_SHA1_UPPER=$(echo "$LEAF_SHA1" | tr 'a-f' 'A-F')

    # Strictly match exactly ONE uncommented declaration for BOTH SHA-1 and SHA-256 in TrustVerification.swift
    ACTIVE_PINS_SHA1=$(/usr/bin/sed -nE 's/^[[:space:]]*static[[:space:]]+let[[:space:]]+trustedLeafCertificateSHA1[[:space:]]*=[[:space:]]*"([0-9a-fA-F]{40})".*/\1/p' "$PROJECT_DIR/DockMinimizer/Services/TrustVerification.swift" | tr 'A-F' 'a-f')
    PIN_COUNT_SHA1=$(printf '%s\n' "$ACTIVE_PINS_SHA1" | grep -cE '^[0-9a-f]{40}$' || true)
    if [ "$PIN_COUNT_SHA1" -ne 1 ] || [ "$ACTIVE_PINS_SHA1" != "$LEAF_SHA1" ]; then
        echo "❌ ERROR: Expected exactly 1 active trustedLeafCertificateSHA1 matching $LEAF_SHA1 in TrustVerification.swift (found count=$PIN_COUNT_SHA1)." >&2
        exit 1
    fi
    ACTIVE_PINS_SHA256=$(/usr/bin/sed -nE 's/^[[:space:]]*static[[:space:]]+let[[:space:]]+trustedLeafCertificateSHA256[[:space:]]*=[[:space:]]*"([0-9a-fA-F]{64})".*/\1/p' "$PROJECT_DIR/DockMinimizer/Services/TrustVerification.swift" | tr 'A-F' 'a-f')
    PIN_COUNT_SHA256=$(printf '%s\n' "$ACTIVE_PINS_SHA256" | grep -cE '^[0-9a-f]{64}$' || true)
    if [ "$PIN_COUNT_SHA256" -ne 1 ] || [ "$ACTIVE_PINS_SHA256" != "$LEAF_SHA256" ]; then
        echo "❌ ERROR: Expected exactly 1 active trustedLeafCertificateSHA256 matching $LEAF_SHA256 in TrustVerification.swift (found count=$PIN_COUNT_SHA256)." >&2
        exit 1
    fi
    RELEASE_REQ="identifier \"$BUNDLE_ID\" and certificate leaf = H\"$LEAF_SHA1\""

    # Copy keychain into private 0700 WORK_DIR so the original stays locked and avoids stale securityd path cache
    cp "$KC" "$WORK_KC"
    chmod 600 "$WORK_KC"
    # Unlock via stdin with proper backslash/quote escaping (never passed on argv or shell-interpolated).
    /usr/bin/python3 - "$KEYCHAIN_PW_FILE" "$WORK_KC" << 'PYEOF'
import subprocess, sys
pw_path, kc_path = sys.argv[1], sys.argv[2]
with open(pw_path, "r", encoding="utf-8") as f:
    pw = f.read().rstrip("\r\n")
def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')
cmd = f'unlock-keychain -p "{esc(pw)}" "{esc(kc_path)}"\n'
res = subprocess.run(["/usr/bin/security", "-i"], input=cmd, text=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
if res.returncode != 0:
    sys.stderr.write(res.stderr)
    sys.exit(res.returncode)
PYEOF
    UNLOCKED_KC=1

    if ! codesign --force -o runtime --keychain "$WORK_KC" -s "$LEAF_SHA1_UPPER" -r="designated => $RELEASE_REQ" "$APP_SRC"; then
        echo "Retrying codesign after temporarily adding $WORK_KC to user keychain search list..."
        OLD_KEYCHAINS=()
        while IFS= read -r line; do
            cleaned=$(echo "$line" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
            if [ -n "$cleaned" ]; then
                OLD_KEYCHAINS+=("$cleaned")
            fi
        done < <(security list-keychains -d user)
        DID_MODIFY_KEYCHAINS=1
        security list-keychains -d user -s "$WORK_KC" ${OLD_KEYCHAINS[@]+"${OLD_KEYCHAINS[@]}"}
        codesign --force -o runtime --keychain "$WORK_KC" -s "$LEAF_SHA1_UPPER" -r="designated => $RELEASE_REQ" "$APP_SRC"
    fi
    codesign --verify --deep --strict --all-architectures -R="$RELEASE_REQ" "$APP_SRC"
    SIGN_VERBOSE="$(codesign -dvvv "$APP_SRC" 2>&1)"
    if ! grep -qE 'flags=.*\(runtime\)' <<< "$SIGN_VERBOSE"; then
        echo "❌ ERROR: Hardened Runtime flag missing on signed bundle $APP_SRC" >&2
        exit 1
    fi
elif [ "${ALLOW_ADHOC:-0}" = "1" ]; then
    echo "⚠️  WARNING: Signing with ad-hoc identity (ALLOW_ADHOC=1) -> $FINAL_DMG. Builds signed this way will be REJECTED by OTA certificate pinning!" >&2
    codesign --force -o runtime -s - -r="designated => identifier \"$BUNDLE_ID\"" "$APP_SRC"
    codesign --verify --deep --strict "$APP_SRC"
else
    echo "❌ ERROR: Signing keychain not found at $KC; see ~/.dockflow-signing/README.txt (or set ALLOW_ADHOC=1 for local dev builds)." >&2
    exit 1
fi
codesign -d -r- "$APP_SRC"

echo "2. Creating read-write DMG image..."
hdiutil create -size 40m -volname "$VOL_NAME" -fs HFS+ -ov "$RW_DMG" >/dev/null

echo "3. Mounting image..."
mkdir -p -m 700 "$MOUNT_DIR"
hdiutil attach "$RW_DMG" -readwrite -nobrowse -mountpoint "$MOUNT_DIR" >/dev/null
sleep 1

echo "4. Copying app and assets..."
mkdir -p "$MOUNT_DIR/.background"
if [ -f "$PROJECT_DIR/scripts/assets/dmg_background.png" ]; then
    cp "$PROJECT_DIR/scripts/assets/dmg_background.png" "$MOUNT_DIR/.background/background.png"
fi
/usr/bin/ditto "$APP_SRC" "$MOUNT_DIR/DockFlow.app"
if [ -n "$RELEASE_REQ" ]; then
    codesign --verify --deep --strict --all-architectures -R="$RELEASE_REQ" "$MOUNT_DIR/DockFlow.app"
    MOUNT_SIGN_VERBOSE="$(codesign -dvvv "$MOUNT_DIR/DockFlow.app" 2>&1)"
    if ! grep -qE 'flags=.*\(runtime\)' <<< "$MOUNT_SIGN_VERBOSE"; then
        echo "❌ ERROR: Hardened Runtime flag missing after copy to DMG" >&2
        exit 1
    fi
fi
ln -s /Applications "$MOUNT_DIR/Applications"

echo "5. Setting window layout via Finder..."
osascript << 'APPLESCRIPT' || true
tell application "Finder"
    tell disk "DockFlow"
        open
        delay 1
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 150, 860, 590}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 108
        set background picture of theViewOptions to file ".background:background.png"
        set position of item "DockFlow.app" of container window to {165, 215}
        set position of item "Applications" of container window to {495, 215}
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT

echo "6. Finalizing image..."
sync
sleep 1
hdiutil detach "$MOUNT_DIR" >/dev/null

echo "7. Compressing into release DMG and generating .sha256..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" -ov >/dev/null
rm -f "$RW_DMG" "$BUNDLE_STAGE" 2>/dev/null || rm -rf "$RW_DMG" "$BUNDLE_STAGE"

(cd "$(dirname "$FINAL_DMG")" && shasum -a 256 "$(basename "$FINAL_DMG")" > "$(basename "$FINAL_SHA")")

echo "✅ Done! Final DMG & SHA-256 created:"
ls -lh "$FINAL_DMG" "$FINAL_SHA"
cat "$FINAL_SHA"
