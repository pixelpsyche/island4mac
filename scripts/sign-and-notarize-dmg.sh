#!/bin/bash
# Sign a prebuilt island4mac.app with Pixel Psyche LLC Developer ID + Hardened Runtime,
# strip redundant standalone bundled plugin executables (now native in-process),
# build ULFO release DMGs, and optionally Apple-notarize + staple + Gatekeeper verify.
#
# Usage:
#   scripts/sign-and-notarize-dmg.sh /path/to/island4mac.app [--notarize macdrive-notary] [--out build/Release]
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "usage: $0 /path/to/island4mac.app [--notarize PROFILE] [--out DIR]"
SRC_APP="$1"
shift
[[ -d "$SRC_APP" ]] || die "app bundle not found: $SRC_APP"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO_ROOT/build/Release"
NOTARY_PROFILE=""
IDENTITY_NAME="${ISLAND4MAC_SIGN_IDENTITY:-Developer ID Application: Pixel Psyche LLC (3K364SBQT3)}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notarize)
            [[ $# -ge 2 ]] || die "--notarize requires a notarytool keychain profile"
            NOTARY_PROFILE="$2"
            shift
            ;;
        --out)
            [[ $# -ge 2 ]] || die "--out requires a directory"
            OUT="$2"
            shift
            ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

SIGN="$(security find-identity -v -p codesigning | awk -v name="$IDENTITY_NAME" 'index($0, name) {print $2; exit}')"
[[ -n "$SIGN" ]] || die "signing identity not found in keychain: $IDENTITY_NAME"

mkdir -p "$OUT"
STAGE="$(mktemp -d /tmp/island4mac-sign.XXXXXX)"
LSREG="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"
MOUNTED_DIR=""
cleanup() {
    if [[ -n "$MOUNTED_DIR" && -d "$MOUNTED_DIR" ]]; then
        hdiutil detach "$MOUNTED_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNTED_DIR" -force -quiet 2>/dev/null || true
    fi
    [[ -d "$STAGE/island4mac.app" ]] && "$LSREG" -u "$STAGE/island4mac.app" >/dev/null 2>&1 || true
    [[ -d "$STAGE/payload/island4mac.app" ]] && "$LSREG" -u "$STAGE/payload/island4mac.app" >/dev/null 2>&1 || true
    rm -rf "$STAGE"
}
trap cleanup EXIT

APP="$STAGE/island4mac.app"
ditto "$SRC_APP" "$APP"

VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
echo "== Signing island4mac ${VERSION} (${BUNDLE_ID})"
echo "   identity: $IDENTITY_NAME ($SIGN)"

# Remove redundant standalone bundled plugin binaries (all 4 run natively in-process in 2.0.0)
for helper in agents clipboard files music; do
    if [[ -f "$APP/Contents/Helpers/$helper" ]]; then
        echo "   pruning redundant helper: Contents/Helpers/$helper (native in-process)"
        rm -f "$APP/Contents/Helpers/$helper"
    fi
done

# Ensure AppIcon.icns exists
if [[ ! -f "$APP/Contents/Resources/AppIcon.icns" && -f "$REPO_ROOT/island4mac/Resources/AppIcon.icns" ]]; then
    cp -X "$REPO_ROOT/island4mac/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# Strip extended attributes / Finder junk
xattr -cr "$APP"

ENTITLEMENTS="$REPO_ROOT/island4mac/Resources/island4mac.entitlements"
SIGN_OPTS=(--force --sign "$SIGN" --options runtime --timestamp)

echo "== [1/4] codesign inner dylibs & helpers"
for dylib in "$APP/Contents/Frameworks/"*.dylib; do
    [[ -f "$dylib" ]] || continue
    codesign "${SIGN_OPTS[@]}" "$dylib"
done
for helper in "$APP/Contents/Helpers/"*; do
    [[ -f "$helper" ]] || continue
    codesign "${SIGN_OPTS[@]}" "$helper"
done

echo "== [2/4] codesign island4mac.app"
codesign "${SIGN_OPTS[@]}" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

for bin in \
    "$APP" \
    "$APP/Contents/Frameworks/libMediaRemoteAdapter.dylib" \
    "$APP/Contents/Helpers/island-claude-hook"; do
    [[ -e "$bin" ]] || continue
    info="$(codesign -dvv "$bin" 2>&1)"
    grep -q 'flags=0x10000(runtime)' <<<"$info" || die "missing Hardened Runtime flag on $bin"
    grep -q '^Timestamp=' <<<"$info" || die "missing Apple secure timestamp on $bin"
    grep -q 'TeamIdentifier=3K364SBQT3' <<<"$info" || die "unexpected TeamIdentifier on $bin"
done

# Keep signed .app copy in OUT for direct launch / memory testing
rm -rf "$OUT/island4mac.app"
ditto "$APP" "$OUT/island4mac.app"

echo "== [3/4] create & sign ULFO DMG"
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"
ditto "$APP" "$PAYLOAD/island4mac.app"
ln -s /Applications "$PAYLOAD/Applications"
if [[ -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
    cp -X "$APP/Contents/Resources/AppIcon.icns" "$PAYLOAD/.VolumeIcon.icns"
fi

RW_DMG="$STAGE/island4mac-rw.dmg"
hdiutil create -volname "island4mac ${VERSION}" -srcfolder "$PAYLOAD" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null
if [[ -f "$PAYLOAD/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
    MOUNTED_DIR="$STAGE/mnt-icon"
    mkdir -p "$MOUNTED_DIR"
    hdiutil attach "$RW_DMG" -mountpoint "$MOUNTED_DIR" -nobrowse -noautoopen -quiet
    SetFile -a C "$MOUNTED_DIR" || true
    hdiutil detach "$MOUNTED_DIR" -quiet
    MOUNTED_DIR=""
fi

VER_DMG="$OUT/island4mac-${VERSION}.dmg"
ALIAS_DMG="$OUT/island4mac.dmg"
rm -f "$VER_DMG" "$ALIAS_DMG" "${VER_DMG}.sha256" "${ALIAS_DMG}.sha256"
hdiutil convert "$RW_DMG" -format ULFO -o "$VER_DMG" >/dev/null
codesign --force --sign "$SIGN" --timestamp "$VER_DMG"
codesign --verify --verbose=2 "$VER_DMG"
hdiutil verify "$VER_DMG" >/dev/null

if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "== [4/4] Apple Notarization (--keychain-profile $NOTARY_PROFILE)"
    xcrun notarytool submit "$VER_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$VER_DMG"
    xcrun stapler validate "$VER_DMG"

    # Also staple and verify the mounted app + Gatekeeper assessment
    MOUNTED_DIR="$STAGE/mnt-verify"
    mkdir -p "$MOUNTED_DIR"
    hdiutil attach "$VER_DMG" -mountpoint "$MOUNTED_DIR" -nobrowse -noautoopen -readonly -quiet
    codesign --verify --deep --strict "$MOUNTED_DIR/island4mac.app"
    spctl -a -vvv -t exec "$MOUNTED_DIR/island4mac.app"
    hdiutil detach "$MOUNTED_DIR" -quiet
    MOUNTED_DIR=""
    spctl -a -vvv -t open --context context:primary-signature "$VER_DMG"
else
    echo "== [4/4] skipping notarization (no --notarize profile passed)"
fi

cp -X "$VER_DMG" "$ALIAS_DMG"
(cd "$OUT" && shasum -a 256 "island4mac-${VERSION}.dmg" > "island4mac-${VERSION}.dmg.sha256")
(cd "$OUT" && shasum -a 256 "island4mac.dmg" > "island4mac.dmg.sha256")

echo "== DONE =="
ls -lh "$VER_DMG" "$ALIAS_DMG"
cat "${VER_DMG}.sha256"
