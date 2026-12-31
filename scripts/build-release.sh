#!/bin/bash
# Pure Command Line Tools build, sign, DMG-package, and Apple-notarize script for island4mac.
# Zero Xcode required: uses swiftc + SDKROOT + codesign + hdiutil + xcrun notarytool.
#
# Usage:
#   scripts/build-release.sh                                 Developer ID signed app + ULFO DMGs (build/Release/)
#   scripts/build-release.sh --notarize macdrive-notary      also submit to Apple Notarization, staple & spctl-verify
#   scripts/build-release.sh --dev [--install]               ad-hoc Debug dev build (com.pixelpsyche.island4mac.dev)
#   scripts/build-release.sh --no-sign [--skip-dmg]          ad-hoc compile & bundle smoke test (no Developer ID needed)
#   scripts/build-release.sh --version 2.0.0 --build 200     override bundle version / build number
#   scripts/build-release.sh --out DIR                       custom output directory (default: build/Release)
#   scripts/build-release.sh --arch arm64|x86_64             target architecture (default: arm64)
#   scripts/build-release.sh --skip-dmg                      build and sign island4mac.app only
#   scripts/build-release.sh --install                       install built app into /Applications/island4mac.app
#
# Environment overrides:
#   ISLAND4MAC_SIGN_IDENTITY   signing identity name (default: Developer ID Application: Pixel Psyche LLC (3K364SBQT3))
#   SDKROOT                    explicit macOS SDK path override
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

MODE=release
SIGN_MODE=developer-id
OUT="$REPO_ROOT/build/Release"
CUSTOM_DMG=""
VERSION="2.0.0"
BUILD_NUMBER="200"
BUNDLE_ID="com.pixelpsyche.island4mac"
BUNDLE_ID_EXPLICIT=0
DISPLAY_NAME="island4mac"
DISPLAY_NAME_EXPLICIT=0
MIN_OS="26.0"
ARCH="arm64"
NOTARY_PROFILE=""
SKIP_DMG=0
INSTALL=0
IDENTITY_NAME="${ISLAND4MAC_SIGN_IDENTITY:-Developer ID Application: Pixel Psyche LLC (3K364SBQT3)}"

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dev)
            MODE=dev
            SIGN_MODE=adhoc
            SKIP_DMG=1
            [[ $BUNDLE_ID_EXPLICIT -eq 0 ]] && BUNDLE_ID="com.pixelpsyche.island4mac.dev"
            [[ $DISPLAY_NAME_EXPLICIT -eq 0 ]] && DISPLAY_NAME="island4mac Dev"
            ;;
        --no-sign|--adhoc)
            SIGN_MODE=adhoc
            ;;
        --release)
            MODE=release
            SIGN_MODE=developer-id
            ;;
        --notarize)
            [[ $# -ge 2 ]] || die "--notarize requires a notarytool keychain profile name"
            NOTARY_PROFILE="$2"
            shift
            ;;
        --out)
            [[ $# -ge 2 ]] || die "--out requires a directory"
            OUT="$2"
            shift
            ;;
        --dmg)
            [[ $# -ge 2 ]] || die "--dmg requires an output .dmg path"
            CUSTOM_DMG="$2"
            shift
            ;;
        --version)
            [[ $# -ge 2 ]] || die "--version requires a version string"
            VERSION="$2"
            shift
            ;;
        --build)
            [[ $# -ge 2 ]] || die "--build requires a build number"
            BUILD_NUMBER="$2"
            shift
            ;;
        --bundle-id)
            [[ $# -ge 2 ]] || die "--bundle-id requires a reverse-DNS identifier"
            BUNDLE_ID="$2"
            BUNDLE_ID_EXPLICIT=1
            shift
            ;;
        --display-name)
            [[ $# -ge 2 ]] || die "--display-name requires a name"
            DISPLAY_NAME="$2"
            DISPLAY_NAME_EXPLICIT=1
            shift
            ;;
        --min-os)
            [[ $# -ge 2 ]] || die "--min-os requires a macOS version (e.g. 26.0)"
            MIN_OS="$2"
            shift
            ;;
        --arch)
            [[ $# -ge 2 ]] || die "--arch requires arm64 or x86_64"
            ARCH="$2"
            shift
            ;;
        --identity)
            [[ $# -ge 2 ]] || die "--identity requires a keychain signing identity name"
            IDENTITY_NAME="$2"
            shift
            ;;
        --skip-dmg)
            SKIP_DMG=1
            ;;
        --install)
            INSTALL=1
            ;;
        -h|--help)
            sed -n '2,20p' "$0"
            exit 0
            ;;
        *)
            die "unknown flag '$1'"
            ;;
    esac
    shift
done

[[ "$ARCH" == "arm64" || "$ARCH" == "x86_64" ]] || die "unsupported --arch '$ARCH' (expected arm64 or x86_64)"
[[ -z "$NOTARY_PROFILE" || "$SIGN_MODE" == "developer-id" ]] || die "--notarize requires Developer ID signing (remove --dev/--no-sign)"
[[ -z "$NOTARY_PROFILE" || "$SKIP_DMG" -eq 0 ]] || die "--notarize requires building the DMG (remove --skip-dmg)"

# Resolve macOS SDK (supports CLT-only environments with no Xcode installed).
SDK="${SDKROOT:-$(xcrun --show-sdk-path 2>/dev/null || true)}"
if [[ -z "$SDK" || ! -d "$SDK/System/Library/Frameworks/AppKit.framework" ]]; then
    SDK="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -V | tail -1 || true)"
fi
[[ -n "$SDK" && -d "$SDK/System/Library/Frameworks/AppKit.framework" ]] || die "no usable macOS SDK found"

# Resolve signing identity.
SIGN="-"
SIGN_OPTS=()
if [[ "$SIGN_MODE" == "developer-id" ]]; then
    SIGN="$(security find-identity -v -p codesigning | awk -v name="$IDENTITY_NAME" 'index($0, name) {print $2; exit}')"
    [[ -n "$SIGN" ]] || die "Developer ID signing identity not found in keychain: $IDENTITY_NAME"
    SIGN_OPTS=(--options runtime --timestamp)
fi

mkdir -p "$OUT"
STAGE="$(mktemp -d /tmp/island4mac-build.XXXXXX)"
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

TARGET="${ARCH}-apple-macos${MIN_OS}"
APP="$STAGE/island4mac.app"
CONTENTS="$APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
HELPERS_DIR="$CONTENTS/Helpers"
RESOURCES_DIR="$CONTENTS/Resources"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR"

echo "== island4mac ${VERSION} (${BUILD_NUMBER}) | mode=${MODE} | sign=${SIGN_MODE} | target=${TARGET}"
echo "   sdk: $SDK"
if [[ "$SIGN_MODE" == "developer-id" ]]; then
    echo "   identity: $IDENTITY_NAME ($SIGN)"
fi

if [[ "$MODE" == "dev" ]]; then
    SWIFT_OPT=(-Onone -D DEBUG -g)
else
    SWIFT_OPT=(-O -whole-module-optimization)
fi

SWIFTC_BASE=(swiftc -sdk "$SDK" -target "$TARGET" -swift-version 5 "${SWIFT_OPT[@]}")
SWIFTC_APP_FLAGS=(-default-isolation MainActor -enable-upcoming-feature MemberImportVisibility)

# 1. Build libMediaRemoteAdapter.dylib (loaded into /usr/bin/perl for Now Playing streaming).
echo "== [1/5] swiftc libMediaRemoteAdapter.dylib"
"${SWIFTC_BASE[@]}" \
    -emit-library \
    -module-name MediaRemoteAdapter \
    -Xlinker -install_name -Xlinker @rpath/libMediaRemoteAdapter.dylib \
    "$REPO_ROOT/Helpers/MediaRemoteAdapter/MediaRemoteAdapter.swift" \
    -o "$FRAMEWORKS_DIR/libMediaRemoteAdapter.dylib"

# 2. Build island-claude-hook (Darwin-only fast-startup CLI bridge for coding agent hooks).
echo "== [2/5] swiftc island-claude-hook"
"${SWIFTC_BASE[@]}" \
    -module-name ClaudeHookBridge \
    "$REPO_ROOT/Helpers/ClaudeHookBridge/main.swift" \
    -o "$HELPERS_DIR/island-claude-hook"

# 3. Partition BundledPlugins:
#    - In-process plugins (no @main in Sources/) compile straight into the main island4mac binary.
#    - Legacy out-of-process plugins (@main + import IslandKit in Sources/) compile against IslandKit
#      and land in Contents/Helpers/<id> so both before/after in-process migration work seamlessly.
APP_SOURCES=()
while IFS= read -r src; do
    [[ -n "$src" ]] && APP_SOURCES+=("$src")
done < <(
    find "$REPO_ROOT/island4mac" "$REPO_ROOT/SharedCore" -type f -name '*.swift' 2>/dev/null
    find "$REPO_ROOT/BundledPlugins" -path '*/Core/*.swift' -type f 2>/dev/null
    find "$REPO_ROOT/BundledPlugins" -path '*/Sources/*.swift' -type f 2>/dev/null | while IFS= read -r psrc; do
        if ! grep -qE '^[[:space:]]*@main\b' "$psrc"; then
            printf '%s\n' "$psrc"
        fi
    done
)
# Sort deterministically for reproducible builds.
SORTED_APP_SOURCES=()
while IFS= read -r src; do
    SORTED_APP_SOURCES+=("$src")
done < <(printf '%s\n' "${APP_SOURCES[@]}" | sort -u)

OUT_OF_PROCESS_PLUGINS=()
if [[ -d "$REPO_ROOT/BundledPlugins" ]]; then
    for pdir in "$REPO_ROOT/BundledPlugins"/*; do
        [[ -d "$pdir/Sources" ]] || continue
        pid="$(basename "$pdir")"
        # Skip building legacy standalone helper binaries when an in-process NativePluginDriver exists
        cap="$(echo "$pid" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')"
        if [[ -f "$REPO_ROOT/island4mac/Plugins/Runtime/Drivers/${cap}NativeDriver.swift" ]]; then
            continue
        fi
        if grep -rqE '^[[:space:]]*@main\b' "$pdir/Sources"; then
            OUT_OF_PROCESS_PLUGINS+=("$pid")
        fi
    done
fi

if [[ ${#OUT_OF_PROCESS_PLUGINS[@]} -gt 0 ]]; then
    echo "== [3/5] swiftc out-of-process bundled plugins (${OUT_OF_PROCESS_PLUGINS[*]})"
    ISLANDKIT_DIR="$STAGE/islandkit"
    mkdir -p "$ISLANDKIT_DIR"
    ISLANDKIT_SOURCES=()
    while IFS= read -r src; do
        ISLANDKIT_SOURCES+=("$src")
    done < <(find "$REPO_ROOT/plugins/IslandKit/Sources/IslandKit" -type f -name '*.swift' | sort)
    "${SWIFTC_BASE[@]}" \
        -parse-as-library \
        -emit-library -static \
        -emit-module \
        -emit-module-path "$ISLANDKIT_DIR/IslandKit.swiftmodule" \
        -module-name IslandKit \
        "${ISLANDKIT_SOURCES[@]}" \
        -o "$ISLANDKIT_DIR/libIslandKit.a"

    SHARED_CORE_SOURCES=()
    while IFS= read -r src; do
        SHARED_CORE_SOURCES+=("$src")
    done < <(find "$REPO_ROOT/SharedCore" -type f -name '*.swift' | sort)

    for pid in "${OUT_OF_PROCESS_PLUGINS[@]}"; do
        P_SOURCES=()
        while IFS= read -r src; do
            P_SOURCES+=("$src")
        done < <(find "$REPO_ROOT/BundledPlugins/$pid/Core" "$REPO_ROOT/BundledPlugins/$pid/Sources" -type f -name '*.swift' 2>/dev/null | sort)
        mod_name="$(echo "$pid" | awk -F- '{for(i=1;i<=NF;i++) printf toupper(substr($i,1,1)) substr($i,2)}')Plugin"
        "${SWIFTC_BASE[@]}" "${SWIFTC_APP_FLAGS[@]}" \
            -parse-as-library \
            -I "$ISLANDKIT_DIR" \
            -module-name "$mod_name" \
            "${SHARED_CORE_SOURCES[@]}" \
            "${P_SOURCES[@]}" \
            "$ISLANDKIT_DIR/libIslandKit.a" \
            -o "$HELPERS_DIR/$pid"
    done
else
    echo "== [3/5] all bundled plugins are in-process (0 external plugin helpers)"
fi

# 4. Build main island4mac executable.
echo "== [4/5] swiftc island4mac (${#SORTED_APP_SOURCES[@]} Swift files)"
"${SWIFTC_BASE[@]}" "${SWIFTC_APP_FLAGS[@]}" \
    -parse-as-library \
    -module-name island4mac \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "${SORTED_APP_SOURCES[@]}" \
    -o "$MACOS_DIR/island4mac"

# 5. Assemble bundle resources, Info.plist, and PkgInfo.
echo "== [5/5] assemble bundle"
if [[ ! -f "$REPO_ROOT/island4mac/Resources/AppIcon.icns" ]]; then
    echo "   AppIcon.icns missing; generating via scripts/generate-appicon.swift"
    swift "$REPO_ROOT/scripts/generate-appicon.swift"
fi
cp -X "$REPO_ROOT/island4mac/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

if [[ -d "$REPO_ROOT/island4mac/Resources/en.lproj" ]]; then
    cp -X -R "$REPO_ROOT/island4mac/Resources/en.lproj" "$RESOURCES_DIR/en.lproj"
fi

# Bundle plugin manifests so PluginStore can discover bundled plugins.
if [[ -d "$REPO_ROOT/BundledPlugins" ]]; then
    for manifest in "$REPO_ROOT/BundledPlugins"/*/plugin.json; do
        [[ -f "$manifest" ]] || continue
        pid="$(basename "$(dirname "$manifest")")"
        mkdir -p "$RESOURCES_DIR/Plugins/$pid"
        cp -X "$manifest" "$RESOURCES_DIR/Plugins/$pid/plugin.json"
    done
fi

# Render Info.plist cleanly (supports Xcode variables in source Info.plist + zero leftovers in output).
python3 - "$REPO_ROOT/island4mac/Resources/Info.plist" "$CONTENTS/Info.plist" \
    "$BUNDLE_ID" "$DISPLAY_NAME" "$VERSION" "$BUILD_NUMBER" "$MIN_OS" <<'PY'
import sys
src, dst, bundle_id, display_name, version, build, min_os = sys.argv[1:]
text = open(src, "r", encoding="utf-8").read()
replacements = {
    "$(DEVELOPMENT_LANGUAGE)": "en",
    "$(EXECUTABLE_NAME)": "island4mac",
    "$(PRODUCT_BUNDLE_IDENTIFIER)": bundle_id,
    "$(PRODUCT_NAME)": "island4mac",
    "$(APP_DISPLAY_NAME)": display_name,
    "$(PRODUCT_BUNDLE_PACKAGE_TYPE)": "APPL",
    "$(MARKETING_VERSION)": version,
    "$(CURRENT_PROJECT_VERSION)": build,
    "$(MACOSX_DEPLOYMENT_TARGET)": min_os,
}
for key, val in replacements.items():
    text = text.replace(key, val)
if "$(" in text:
    leftovers = [line.strip() for line in text.splitlines() if "$(" in line]
    sys.exit(f"error: unexpanded Xcode variables in Info.plist: {leftovers}")
open(dst, "w", encoding="utf-8").write(text)
PY

printf 'APPL????' > "$CONTENTS/PkgInfo"
plutil -lint -s "$CONTENTS/Info.plist" "$REPO_ROOT/island4mac/Resources/island4mac.entitlements"
xattr -cr "$APP" 2>/dev/null || true

# Code sign inside-out with Hardened Runtime + Apple timestamp (for Developer ID).
echo "== codesign ($SIGN_MODE)"
codesign --force --sign "$SIGN" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} \
    --identifier "${BUNDLE_ID}.mediaremote" \
    "$FRAMEWORKS_DIR/libMediaRemoteAdapter.dylib"

codesign --force --sign "$SIGN" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} \
    --identifier "${BUNDLE_ID}.claude-hook" \
    "$HELPERS_DIR/island-claude-hook"

for pid in "${OUT_OF_PROCESS_PLUGINS[@]+"${OUT_OF_PROCESS_PLUGINS[@]}"}"; do
    [[ -n "$pid" ]] || continue
    codesign --force --sign "$SIGN" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} \
        --identifier "${BUNDLE_ID}.plugin.${pid}" \
        "$HELPERS_DIR/$pid"
done

codesign --force --sign "$SIGN" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} \
    --entitlements "$REPO_ROOT/island4mac/Resources/island4mac.entitlements" \
    "$APP"

codesign --verify --deep --strict "$APP"

verify_signed_macho() {
    local target="$1"
    local info
    info="$(codesign -dvv "$target" 2>&1)"
    if [[ "$SIGN_MODE" == "developer-id" ]]; then
        grep -q 'flags=0x10000(runtime)' <<<"$info" || die "missing Hardened Runtime flag on $target"
        grep -q '^Timestamp=' <<<"$info" || die "missing secure Apple timestamp on $target"
    fi
}

verify_signed_macho "$APP"
verify_signed_macho "$HELPERS_DIR/island-claude-hook"
for pid in "${OUT_OF_PROCESS_PLUGINS[@]+"${OUT_OF_PROCESS_PLUGINS[@]}"}"; do
    [[ -n "$pid" ]] || continue
    verify_signed_macho "$HELPERS_DIR/$pid"
done
if [[ "$SIGN_MODE" == "developer-id" ]]; then
    dylib_info="$(codesign -dvv "$FRAMEWORKS_DIR/libMediaRemoteAdapter.dylib" 2>&1)"
    grep -q '^Timestamp=' <<<"$dylib_info" || die "missing secure Apple timestamp on libMediaRemoteAdapter.dylib"
fi

# Copy signed .app bundle to output directory.
DEST_APP="$OUT/island4mac.app"
rm -rf "$DEST_APP"
ditto "$APP" "$DEST_APP"
echo "== built app: $DEST_APP"

# Optional DMG packaging, signing, and Apple Notarization.
if [[ "$SKIP_DMG" -eq 0 ]]; then
    VER_DMG="${CUSTOM_DMG:-$OUT/island4mac-${VERSION}.dmg}"
    LATEST_DMG="$OUT/island4mac.dmg"
    mkdir -p "$(dirname "$VER_DMG")"

    PAYLOAD="$STAGE/payload"
    mkdir -p "$PAYLOAD"
    ditto "$APP" "$PAYLOAD/island4mac.app"
    ln -s /Applications "$PAYLOAD/Applications"
    cp -X "$REPO_ROOT/island4mac/Resources/AppIcon.icns" "$PAYLOAD/.VolumeIcon.icns"

    VOLNAME="island4mac ${VERSION}"
    RW_DMG="$STAGE/island4mac-rw.dmg"
    echo "== create DMG ($VOLNAME)"
    hdiutil create -volname "$VOLNAME" -srcfolder "$PAYLOAD" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null

    if command -v SetFile >/dev/null 2>&1; then
        RW_MNT="$STAGE/rw-mnt"
        mkdir -p "$RW_MNT"
        hdiutil attach "$RW_DMG" -mountpoint "$RW_MNT" -nobrowse -noautoopen -quiet
        MOUNTED_DIR="$RW_MNT"
        SetFile -a C "$RW_MNT" || true
        hdiutil detach "$RW_MNT" -quiet
        MOUNTED_DIR=""
    fi

    rm -f "$VER_DMG" "${VER_DMG}.sha256"
    echo "== compress DMG (ULFO / LZFSE)"
    hdiutil convert "$RW_DMG" -format ULFO -o "$VER_DMG" >/dev/null

    echo "== sign DMG ($SIGN_MODE)"
    if [[ "$SIGN_MODE" == "developer-id" ]]; then
        codesign --force --sign "$SIGN" --timestamp "$VER_DMG"
        codesign --verify --verbose=2 "$VER_DMG"
    else
        codesign --force --sign - "$VER_DMG"
    fi
    hdiutil verify "$VER_DMG" >/dev/null

    if [[ -n "$NOTARY_PROFILE" ]]; then
        echo "== submit to Apple Notarization (profile: $NOTARY_PROFILE)"
        xcrun notarytool submit "$VER_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        echo "== staple & validate notarization ticket"
        xcrun stapler staple "$VER_DMG"
        xcrun stapler validate "$VER_DMG"
        spctl -a -vvv -t open --context context:primary-signature "$VER_DMG"
    fi

    # Mount read-only and verify everything users will run.
    echo "== verify signed app inside mounted DMG"
    VERIFY_MNT="$STAGE/verify-mnt"
    mkdir -p "$VERIFY_MNT"
    hdiutil attach "$VER_DMG" -mountpoint "$VERIFY_MNT" -nobrowse -noautoopen -readonly -quiet
    MOUNTED_DIR="$VERIFY_MNT"
    codesign --verify --deep --strict "$VERIFY_MNT/island4mac.app"
    verify_signed_macho "$VERIFY_MNT/island4mac.app"
    verify_signed_macho "$VERIFY_MNT/island4mac.app/Contents/Helpers/island-claude-hook"
    if [[ -n "$NOTARY_PROFILE" ]]; then
        spctl -a -vvv -t exec "$VERIFY_MNT/island4mac.app"
    fi
    hdiutil detach "$VERIFY_MNT" -quiet
    MOUNTED_DIR=""

    (cd "$(dirname "$VER_DMG")" && shasum -a 256 "$(basename "$VER_DMG")") > "${VER_DMG}.sha256"
    SIZE="$(du -sh "$VER_DMG" | awk '{print $1}')"

    # Keep a stable island4mac.dmg copy beside the versioned DMG (unless --dmg was customized).
    if [[ -z "$CUSTOM_DMG" && "$VER_DMG" != "$LATEST_DMG" ]]; then
        rm -f "$LATEST_DMG" "${LATEST_DMG}.sha256"
        cp -X "$VER_DMG" "$LATEST_DMG"
        (cd "$(dirname "$LATEST_DMG")" && shasum -a 256 "$(basename "$LATEST_DMG")") > "${LATEST_DMG}.sha256"
    fi

    echo "== release DMG ready"
    echo "   versioned: $VER_DMG ($SIZE)"
    echo "   sha256:    $(cat "${VER_DMG}.sha256")"
    [[ -z "$CUSTOM_DMG" ]] && echo "   latest:    $LATEST_DMG"
    if [[ -z "$NOTARY_PROFILE" && "$SIGN_MODE" == "developer-id" ]]; then
        echo "   notarize next:"
        echo "     scripts/build-release.sh --notarize macdrive-notary"
    fi
fi

# Optional install into /Applications (dev builds never clobber the release app).
if [[ "$INSTALL" -eq 1 ]]; then
    if [[ "$MODE" == "dev" ]]; then
        INSTALL_DST="/Applications/island4mac Dev.app"
    else
        INSTALL_DST="/Applications/island4mac.app"
    fi
    echo "== install $INSTALL_DST"
    pkill -x island4mac 2>/dev/null || true
    sleep 0.3
    "$LSREG" -u "$DEST_APP" >/dev/null 2>&1 || true
    rm -rf "$INSTALL_DST"
    ditto "$DEST_APP" "$INSTALL_DST"
    "$LSREG" -f "$INSTALL_DST" >/dev/null 2>&1 || true
    echo "== installed $INSTALL_DST"
fi
