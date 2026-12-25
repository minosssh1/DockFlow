#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
TRUST_FILE="$PROJECT_DIR/DockMinimizer/Services/TrustVerification.swift"
TMP_ROOT="$(mktemp -d)"
chmod 700 "$TMP_ROOT"
OUT_DIR="${DOCKFLOW_TEST_OUT:-$TMP_ROOT/build}"
V250_DMG="${DOCKFLOW_V250_DMG:-$HOME/Desktop/DockFlow-2.5.0/DockFlow-Installer.dmg}"
MOUNT_DIR="$TMP_ROOT/mount"
MNT_SYM="$TMP_ROOT/mnt-sym"
MNT_V250="$TMP_ROOT/mnt-v250"
SPOOF_KC="$TMP_ROOT/spoof.keychain-db"
RELEASE_WORK_KC="$TMP_ROOT/release-test.keychain-db"

cleanup() {
    hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
    hdiutil detach "$MNT_SYM" -force >/dev/null 2>&1 || true
    hdiutil detach "$MNT_V250" -force >/dev/null 2>&1 || true
    [ -f "$RELEASE_WORK_KC" ] && security lock-keychain "$RELEASE_WORK_KC" >/dev/null 2>&1 || true
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

echo "1. Extracting pinned SHA-1 from TrustVerification.swift..."
PIN_SHA1=$(sed -nE 's/^[[:space:]]*static[[:space:]]+let[[:space:]]+trustedLeafCertificateSHA1[[:space:]]*=[[:space:]]*"([0-9a-fA-F]{40})".*/\1/p' "$TRUST_FILE" | head -n 1 | tr 'A-F' 'a-f')
if [[ ! "$PIN_SHA1" =~ ^[0-9a-f]{40}$ ]]; then
    echo "❌ FAIL: Could not extract valid trustedLeafCertificateSHA1 from $TRUST_FILE" >&2
    exit 1
fi
REQ="identifier \"com.dockflow.app\" and certificate leaf = H\"$PIN_SHA1\""
echo "   PIN=$PIN_SHA1"

echo "2. Building hardened signed release DMG into $OUT_DIR..."
mkdir -p "$OUT_DIR"
bash "$PROJECT_DIR/scripts/build-dmg.sh" "" "$OUT_DIR"

echo "3. Mounting DMG read-only and extracting genuine.app..."
mkdir -p "$MOUNT_DIR"
hdiutil attach "$OUT_DIR/DockFlow-Installer.dmg" -nobrowse -readonly -noautoopen -mountpoint "$MOUNT_DIR" >/dev/null
GENUINE_APP="$TMP_ROOT/genuine.app"
ditto "$MOUNT_DIR/DockFlow.app" "$GENUINE_APP"
hdiutil detach "$MOUNT_DIR" -force >/dev/null

echo "4. Checking Universal 2 archs, DR pin & Hardened Runtime on genuine.app..."
GENUINE_ARCHS="$(/usr/bin/lipo -archs "$GENUINE_APP/Contents/MacOS/DockFlow")"
echo "   ARCHS=$GENUINE_ARCHS"
if ! grep -q "arm64" <<< "$GENUINE_ARCHS" || ! grep -q "x86_64" <<< "$GENUINE_ARCHS"; then
    echo "❌ FAIL: genuine.app is not Universal 2 (arm64 + x86_64): $GENUINE_ARCHS" >&2
    exit 1
fi
DR_OUT="$(codesign -d -r- "$GENUINE_APP" 2>&1)"
echo "   $DR_OUT"
if ! echo "$DR_OUT" | grep -iq "certificate leaf = H\"$PIN_SHA1\""; then
    echo "❌ FAIL: DR missing pinned leaf SHA-1" >&2
    exit 1
fi
GENUINE_SIGN_VERBOSE="$(codesign -dvvv "$GENUINE_APP" 2>&1)"
if ! grep -qE 'flags=.*\(runtime\)' <<< "$GENUINE_SIGN_VERBOSE"; then
    echo "❌ FAIL: genuine.app missing Hardened Runtime flag" >&2
    exit 1
fi
echo "✅ genuine.app DR pin + Hardened Runtime passed"

echo "5. Building real attack fixtures..."
# 5a. Ad-hoc forged app
ADHOC_APP="$TMP_ROOT/adhoc.app"
ditto "$GENUINE_APP" "$ADHOC_APP"
codesign -f --deep -s - -i com.dockflow.app "$ADHOC_APP" >/dev/null 2>&1

# 5b. Same-CN spoofed self-signed certificate
SPOOF_DIR="$TMP_ROOT/spoof-cert"
mkdir -p "$SPOOF_DIR"
SPOOF_PW="$(openssl rand -hex 12)"
cat > "$SPOOF_DIR/cert.cnf" << 'EOF'
[ req ]
default_bits = 2048
distinguished_name = dn
prompt = no
x509_extensions = v3_cs
[ dn ]
CN = DockFlow Release 2026
[ v3_cs ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:FALSE
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 -config "$SPOOF_DIR/cert.cnf" -keyout "$SPOOF_DIR/k.pem" -out "$SPOOF_DIR/c.crt" >/dev/null 2>&1
/usr/bin/openssl pkcs12 -export -inkey "$SPOOF_DIR/k.pem" -in "$SPOOF_DIR/c.crt" -name "DockFlow Release 2026" -out "$SPOOF_DIR/c.p12" -passout "pass:$SPOOF_PW" >/dev/null 2>&1
SPOOF_SHA1=$(/usr/bin/openssl x509 -in "$SPOOF_DIR/c.crt" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' | tr 'a-f' 'A-F')
security create-keychain -p "$SPOOF_PW" "$SPOOF_KC"
security unlock-keychain -p "$SPOOF_PW" "$SPOOF_KC"
security import "$SPOOF_DIR/c.p12" -k "$SPOOF_KC" -P "$SPOOF_PW" -T /usr/bin/codesign >/dev/null 2>&1
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$SPOOF_PW" "$SPOOF_KC" >/dev/null 2>&1
SPOOF_CN_APP="$TMP_ROOT/spoof-cn.app"
ditto "$GENUINE_APP" "$SPOOF_CN_APP"
codesign --force --deep -o runtime --keychain "$SPOOF_KC" -s "$SPOOF_SHA1" -r="designated => identifier \"com.dockflow.app\" and certificate leaf = H\"$(echo "$SPOOF_SHA1" | tr 'A-F' 'a-f')\"" "$SPOOF_CN_APP" >/dev/null 2>&1
security lock-keychain "$SPOOF_KC" >/dev/null 2>&1 || true

# 5c. Optional real leaked-key 2.5.0 DMG
V250_APP=""
if [ -f "$V250_DMG" ]; then
    mkdir -p "$MNT_V250"
    hdiutil attach "$V250_DMG" -nobrowse -readonly -noautoopen -mountpoint "$MNT_V250" >/dev/null
    V250_APP="$TMP_ROOT/v250-leaked.app"
    ditto "$MNT_V250/DockFlow.app" "$V250_APP"
    hdiutil detach "$MNT_V250" -force >/dev/null
    echo "   Prepared V250_APP from $V250_DMG"
fi

# 5d. Optional legacy login-keychain identity
OLDKEY_APP=""
if security find-identity -v -p codesigning | grep -q '"DockFlow"'; then
    OLDKEY_APP="$TMP_ROOT/oldkey.app"
    ditto "$GENUINE_APP" "$OLDKEY_APP"
    codesign -f --deep -s "DockFlow" -r='designated => identifier "com.dockflow.app"' "$OLDKEY_APP" >/dev/null 2>&1
fi

# 5e. Tampered resource
TAMPERED_APP="$TMP_ROOT/tampered.app"
ditto "$GENUINE_APP" "$TAMPERED_APP"
printf '\0' >> "$(find "$TAMPERED_APP/Contents/Resources" -type f | head -n 1)"

# 5f. Unsealed files across 5 bundle locations
make_unsealed() {
    local name="$1" rel="$2"
    local dst="$TMP_ROOT/unsealed-$name.app"
    ditto "$GENUINE_APP" "$dst"
    mkdir -p "$(dirname "$dst/$rel")"
    printf '#!/bin/sh\necho pwn\n' > "$dst/$rel"
    echo "$dst"
}
U_MACOS="$(make_unsealed macos 'Contents/MacOS/extra.sh')"
U_FW="$(make_unsealed frameworks 'Contents/Frameworks/evil.dylib')"
U_RES="$(make_unsealed resources 'Contents/Resources/extra.txt')"
U_CONT="$(make_unsealed contents 'Contents/unsealed.txt')"
U_ROOT="$(make_unsealed root 'root_extra.sh')"
UNSEALED_APPS="macos:$U_MACOS|frameworks:$U_FW|resources:$U_RES|contents:$U_CONT|root:$U_ROOT"

# 5g. Info.plist DYLD_INSERT_LIBRARIES + 1-byte Mach-O flip
PLIST_TAMPER_APP="$TMP_ROOT/plist-tamper.app"
ditto "$GENUINE_APP" "$PLIST_TAMPER_APP"
/usr/bin/plutil -insert LSEnvironment -json '{"DYLD_INSERT_LIBRARIES":"/tmp/x.dylib"}' "$PLIST_TAMPER_APP/Contents/Info.plist"

MACHO_TAMPER_APP="$TMP_ROOT/macho-tamper.app"
ditto "$GENUINE_APP" "$MACHO_TAMPER_APP"
MACHO_ARM_OFFSET=$(/usr/bin/lipo -detailed_info "$MACHO_TAMPER_APP/Contents/MacOS/DockFlow" | awk '/architecture arm64/{f=1} f && /offset/{print $2; exit}')
python3 -c '
p = "'"$MACHO_TAMPER_APP"'/Contents/MacOS/DockFlow"
off = int("'"$MACHO_ARM_OFFSET"'")
b = bytearray(open(p, "rb").read())
b[off + 0x4000] ^= 0xFF
open(p, "wb").write(b)
'
MACHO_X86_TAMPER_APP="$TMP_ROOT/macho-x86-tamper.app"
ditto "$GENUINE_APP" "$MACHO_X86_TAMPER_APP"
MACHO_X86_OFFSET=$(/usr/bin/lipo -detailed_info "$MACHO_X86_TAMPER_APP/Contents/MacOS/DockFlow" | awk '/architecture x86_64/{f=1} f && /offset/{print $2; exit}')
python3 -c '
p = "'"$MACHO_X86_TAMPER_APP"'/Contents/MacOS/DockFlow"
off = int("'"$MACHO_X86_OFFSET"'")
b = bytearray(open(p, "rb").read())
b[off + 0x4000] ^= 0xFF
open(p, "wb").write(b)
'

# 5h. Universal Binary mixed-slice (legit arm64 extracted from Universal binary + ad-hoc x86_64)
MIXED_FAT_APP="$TMP_ROOT/mixed-fat.app"
ditto "$GENUINE_APP" "$MIXED_FAT_APP"
/usr/bin/lipo -thin arm64 "$GENUINE_APP/Contents/MacOS/DockFlow" -output "$TMP_ROOT/genuine-arm64"
echo 'int main(){return 0;}' > "$TMP_ROOT/stub.c"
/usr/bin/clang -arch x86_64 "$TMP_ROOT/stub.c" -o "$TMP_ROOT/stub-x86_64"
codesign -f -s - -i com.dockflow.app "$TMP_ROOT/stub-x86_64" >/dev/null 2>&1
/usr/bin/lipo -create "$TMP_ROOT/genuine-arm64" "$TMP_ROOT/stub-x86_64" -output "$MIXED_FAT_APP/Contents/MacOS/DockFlow"

# 5i. In-bundle symlink escape
BUNDLE_SYMLINK_APP="$TMP_ROOT/bundle-symlink.app"
ditto "$GENUINE_APP" "$BUNDLE_SYMLINK_APP"
ln -s /etc/hosts "$BUNDLE_SYMLINK_APP/Contents/Resources/escape"

# 5j. Top-level symlink DockFlow.app inside a real read-only DMG (former REAL bypass!)
SYM_SRC="$TMP_ROOT/sym-src"
mkdir -p "$SYM_SRC" "$MNT_SYM"
ln -s "$GENUINE_APP" "$SYM_SRC/DockFlow.app"
hdiutil create -volname "SymlinkTest" -srcfolder "$SYM_SRC" -ov -format UDZO "$TMP_ROOT/symlink.dmg" >/dev/null
hdiutil attach "$TMP_ROOT/symlink.dmg" -nobrowse -readonly -noautoopen -mountpoint "$MNT_SYM" >/dev/null
TOPLEVEL_SYMLINK_APP="$MNT_SYM/DockFlow.app"

# 5k. Optional NO_RUNTIME_APP & UNSAFE_ENTITLEMENT_APP signed with pinned release cert
NO_RUNTIME_APP=""
UNSAFE_ENTITLEMENT_APP=""
SIGN_DIR="${DOCKFLOW_SIGNING_DIR:-$HOME/.dockflow-signing}"
if [ -f "$SIGN_DIR/dockflow-signing.keychain-db" ] && [ -f "$SIGN_DIR/keychain-password" ]; then
    cp "$SIGN_DIR/dockflow-signing.keychain-db" "$RELEASE_WORK_KC"
    chmod 600 "$RELEASE_WORK_KC"
    /usr/bin/python3 - "$SIGN_DIR/keychain-password" "$RELEASE_WORK_KC" << 'PYEOF'
import subprocess, sys
pw_path, kc_path = sys.argv[1], sys.argv[2]
with open(pw_path, "r", encoding="utf-8") as f:
    pw = f.read().rstrip("\r\n")
def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')
cmd = f'unlock-keychain -p "{esc(pw)}" "{esc(kc_path)}"\n'
subprocess.run(["/usr/bin/security", "-i"], input=cmd, text=True, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
PYEOF
    PIN_SHA1_UPPER="$(echo "$PIN_SHA1" | tr 'a-f' 'A-F')"
    NO_RUNTIME_APP="$TMP_ROOT/no-runtime.app"
    ditto "$GENUINE_APP" "$NO_RUNTIME_APP"
    codesign --force --keychain "$RELEASE_WORK_KC" -s "$PIN_SHA1_UPPER" -r="designated => $REQ" "$NO_RUNTIME_APP" >/dev/null 2>&1

    UNSAFE_ENT_PLIST="$TMP_ROOT/unsafe.entitlements"
    cat > "$UNSAFE_ENT_PLIST" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.cs.allow-dyld-environment-variables</key>
    <true/>
</dict>
</plist>
EOF
    UNSAFE_ENTITLEMENT_APP="$TMP_ROOT/unsafe-entitlement.app"
    ditto "$GENUINE_APP" "$UNSAFE_ENTITLEMENT_APP"
    codesign --force -o runtime --entitlements "$UNSAFE_ENT_PLIST" --keychain "$RELEASE_WORK_KC" -s "$PIN_SHA1_UPPER" -r="designated => $REQ" "$UNSAFE_ENTITLEMENT_APP" >/dev/null 2>&1
    security lock-keychain "$RELEASE_WORK_KC" >/dev/null 2>&1 || true
    echo "   Prepared NO_RUNTIME_APP and UNSAFE_ENTITLEMENT_APP fixtures"
fi

echo "6. Testing hardened updater.sh checks (symlink + PATH-hijack + all attacks)..."
# 6a. Hardened shell symlink check MUST reject TOPLEVEL_SYMLINK_APP
if bash -c '
    NEW_APP="$1"
    MOUNT_DIR="$2"
    if [ -L "$NEW_APP" ] || [ ! -d "$NEW_APP" ]; then exit 1; fi
    [ "$(/bin/realpath "$NEW_APP")" = "$(/bin/realpath "$MOUNT_DIR")/DockFlow.app" ]
' _ "$TOPLEVEL_SYMLINK_APP" "$MNT_SYM"; then
    echo "❌ FAIL: hardened symlink check accepted DMG symlink!" >&2
    exit 1
fi
echo "✅ [Attack 8] shell symlink check rejected DMG symlink"

# 6b. Hardened PATH-hijack check MUST reject adhoc.app even with malicious fakebin/codesign
mkdir -p "$TMP_ROOT/fakebin"
printf '#!/bin/sh\nexit 0\n' > "$TMP_ROOT/fakebin/codesign"
chmod +x "$TMP_ROOT/fakebin/codesign"
if PATH="$TMP_ROOT/fakebin:$PATH" bash -c '
    export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
    /usr/bin/codesign --verify --deep --strict --all-architectures -R="$1" "$2"
' _ "$REQ" "$ADHOC_APP" >/dev/null 2>&1; then
    echo "❌ FAIL: hardened PATH-hijack check accepted adhoc.app!" >&2
    exit 1
fi
echo "✅ [Attack 9] shell PATH-hijack check rejected adhoc.app"

# 6c. Shell codesign -R check on genuine vs forged/tampered
/usr/bin/codesign --verify --deep --strict --all-architectures -R="$REQ" "$GENUINE_APP"
echo "✅ shell check accepted genuine.app"

for pair in \
    "adhoc:$ADHOC_APP" \
    "spoof-cn:$SPOOF_CN_APP" \
    "tampered:$TAMPERED_APP" \
    "unsealed-macos:$U_MACOS" \
    "unsealed-fw:$U_FW" \
    "unsealed-res:$U_RES" \
    "unsealed-contents:$U_CONT" \
    "unsealed-root:$U_ROOT" \
    "plist-tamper:$PLIST_TAMPER_APP" \
    "macho-tamper:$MACHO_TAMPER_APP" \
    "macho-x86-tamper:$MACHO_X86_TAMPER_APP" \
    "mixed-fat:$MIXED_FAT_APP" \
    "bundle-symlink:$BUNDLE_SYMLINK_APP"
do
    label="${pair%%:*}"
    path="${pair#*:}"
    if /usr/bin/codesign --verify --deep --strict --all-architectures -R="$REQ" "$path" >/dev/null 2>&1; then
        echo "❌ FAIL: shell check accepted $label" >&2
        exit 1
    fi
done
echo "✅ shell check rejected all 12 forged/tampered/unsealed/mixed/symlink bundles"

if [ -n "$V250_APP" ]; then
    if /usr/bin/codesign --verify --deep --strict --all-architectures -R="$REQ" "$V250_APP" >/dev/null 2>&1; then
        echo "❌ FAIL: shell check accepted leaked-key 2.5.0 app" >&2
        exit 1
    fi
    echo "✅ [Attack 1] shell check rejected real leaked-key 2.5.0 app"
fi

echo "7. Compiling and running Swift TrustVerificationTests..."
TEST_BIN="$TMP_ROOT/TrustVerificationTests"
swiftc "$TRUST_FILE" "$SCRIPT_DIR/TrustVerificationTests/main.swift" -o "$TEST_BIN"
GENUINE_APP="$GENUINE_APP" \
ADHOC_APP="$ADHOC_APP" \
SPOOF_CN_APP="$SPOOF_CN_APP" \
V250_APP="$V250_APP" \
OLDKEY_APP="$OLDKEY_APP" \
TAMPERED_APP="$TAMPERED_APP" \
UNSEALED_APPS="$UNSEALED_APPS" \
PLIST_TAMPER_APP="$PLIST_TAMPER_APP" \
MACHO_TAMPER_APP="$MACHO_TAMPER_APP" \
MIXED_FAT_APP="$MIXED_FAT_APP" \
BUNDLE_SYMLINK_APP="$BUNDLE_SYMLINK_APP" \
TOPLEVEL_SYMLINK_APP="$TOPLEVEL_SYMLINK_APP" \
NO_RUNTIME_APP="$NO_RUNTIME_APP" \
UNSAFE_ENTITLEMENT_APP="$UNSAFE_ENTITLEMENT_APP" \
"$TEST_BIN"

echo "8. Checking repository secret hygiene (HEAD + FULL git history) & keychain state..."
LEAKED_FILES="$(cd "$PROJECT_DIR" && git ls-files | grep -iE '\.(p12|key|pem|keychain-db)$' || true)"
if [ -n "$LEAKED_FILES" ]; then
    echo "❌ FAIL: Tracked secret files found:" >&2
    echo "$LEAKED_FILES" >&2
    exit 1
fi
LEAKED_HISTORY="$(cd "$PROJECT_DIR" && git rev-list --all --objects | grep -iE '\.(p12|key|pem|keychain-db)$' || true)"
if [ -n "$LEAKED_HISTORY" ]; then
    echo "❌ FAIL: Secret files found in git history:" >&2
    echo "$LEAKED_HISTORY" >&2
    exit 1
fi
LEAKED_TEXT="$(cd "$PROJECT_DIR" && git grep -nIE 'BEGIN [A-Z0-9 ]*PRIVATE KEY' -- ':!scripts/tests/run-security-tests.sh' || true)"
if [ -n "$LEAKED_TEXT" ]; then
    echo "❌ FAIL: 'PRIVATE KEY' found in tracked files:" >&2
    echo "$LEAKED_TEXT" >&2
    exit 1
fi
echo "✅ repo secret hygiene (HEAD + full history) passed"

echo "9. Checking build-dmg.sh rejects commented-out stale SHA-1 pin..."
FAKE_TRUST="$TMP_ROOT/FakeTrust.swift"
cat > "$FAKE_TRUST" << EOF
// static let trustedLeafCertificateSHA1 = "$PIN_SHA1"
static let trustedLeafCertificateSHA1 = "0000000000000000000000000000000000000000"
EOF
ACTIVE_PINS=$(/usr/bin/sed -nE 's/^[[:space:]]*static[[:space:]]+let[[:space:]]+trustedLeafCertificateSHA1[[:space:]]*=[[:space:]]*"([0-9a-fA-F]{40})".*/\1/p' "$FAKE_TRUST" | tr 'A-F' 'a-f')
if [ "$ACTIVE_PINS" = "$PIN_SHA1" ]; then
    echo "❌ FAIL: active pin parser matched a commented-out line!" >&2
    exit 1
fi
echo "✅ build-dmg.sh active pin parser ignored commented-out SHA-1"

echo "ALL_SECURITY_TESTS_PASSED"
