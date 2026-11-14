#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Thermo"
BINARY="Thermo"
BUILD="$SCRIPT_DIR/build"
BUNDLE="$BUILD/$APP_NAME.app"

VERSION="$(cat "$SCRIPT_DIR/VERSION")"                                   # single source of truth
BUILD_NUMBER="$(git -C "$SCRIPT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
MIN_MACOS="13.0"

SRCS=(
    "$SCRIPT_DIR/TempMonitorApp.swift"
    "$SCRIPT_DIR/SensorManager.swift"
    "$SCRIPT_DIR/DashboardView.swift"
    "$SCRIPT_DIR/SettingsView.swift"
    "$SCRIPT_DIR/Observability.swift"
)

# Sentry (crash reporting) is statically linked from a vendored xcframework —
# no embedded framework, so nothing to re-sign and no hardened-runtime library
# validation to worry about. build.sh fetches it on demand.
SENTRY_SLICE="$SCRIPT_DIR/vendor/Sentry.xcframework/macos-arm64_arm64e_x86_64"
if [ ! -d "$SENTRY_SLICE/Sentry.framework" ]; then
    "$SCRIPT_DIR/vendor.sh"
fi

echo "Building $APP_NAME $VERSION (build $BUILD_NUMBER)..."

rm -rf "$BUILD"
mkdir -p "$BUILD"

SDK="$(xcrun --show-sdk-path)"

# Compile one slice per architecture, then combine into a universal binary.
compile_slice() {
    local arch="$1"
    echo "  compiling $arch slice..."
    swiftc \
        -parse-as-library \
        -target "${arch}-apple-macos${MIN_MACOS}" \
        -sdk "$SDK" \
        -framework SwiftUI \
        -framework AppKit \
        -framework IOKit \
        -framework ServiceManagement \
        -F "$SENTRY_SLICE" \
        -framework Sentry \
        -framework Security \
        -framework SystemConfiguration \
        -Xlinker -ObjC \
        -lc++ -lz \
        -g \
        -O \
        -o "$BUILD/$BINARY-$arch" \
        "${SRCS[@]}"
}

compile_slice arm64
compile_slice x86_64

echo "  creating universal binary (arm64 + x86_64)..."
lipo -create -output "$BUILD/$BINARY" "$BUILD/$BINARY-arm64" "$BUILD/$BINARY-x86_64"
rm -f "$BUILD/$BINARY-arm64" "$BUILD/$BINARY-x86_64"

# Generate a dSYM so Sentry can symbolicate release crash reports
echo "  generating dSYM..."
dsymutil "$BUILD/$BINARY" -o "$BUILD/$APP_NAME.dSYM" 2>/dev/null || echo "  (dsymutil skipped)"

# Assemble the .app bundle
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"
cp "$BUILD/$BINARY" "$BUNDLE/Contents/MacOS/"
cp "$SCRIPT_DIR/Info.plist" "$BUNDLE/Contents/"
cp "$SCRIPT_DIR/Thermo.icns" "$BUNDLE/Contents/Resources/"
cp "$SCRIPT_DIR/PrivacyInfo.xcprivacy" "$BUNDLE/Contents/Resources/"

# Inject version from the VERSION file (source of truth) + git-derived build number
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$BUNDLE/Contents/Info.plist"

# Bake the Sentry DSN into the bundle. Empty until you configure it (env
# SENTRY_DSN, or a git-ignored sentry-dsn.txt) — with no DSN the app never
# starts Sentry and never prompts for consent, so it stays fully inert.
SENTRY_DSN="${SENTRY_DSN:-}"
if [ -z "$SENTRY_DSN" ] && [ -f "$SCRIPT_DIR/sentry-dsn.txt" ]; then
    SENTRY_DSN="$(tr -d '[:space:]' < "$SCRIPT_DIR/sentry-dsn.txt")"
fi
/usr/libexec/PlistBuddy -c "Add :SentryDSN string $SENTRY_DSN" "$BUNDLE/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :SentryDSN $SENTRY_DSN" "$BUNDLE/Contents/Info.plist"
[ -n "$SENTRY_DSN" ] && echo "  Sentry DSN: configured" || echo "  Sentry DSN: not set (crash reporting inert)"

# Code signing.
#   - If a "Developer ID Application" certificate is installed: sign with it,
#     hardened runtime, and a secure timestamp → notarizable & distributable.
#   - Otherwise: ad-hoc sign with hardened runtime → runs on this Mac and lets
#     you validate the hardened-runtime flag before a cert exists.
# Thermo.entitlements is intentionally an empty dict: the app is not sandboxed
# (the IOKit sensor API is incompatible with the App Sandbox) and needs no
# special entitlements — IOKit is an Apple platform framework, so it loads fine
# under the hardened runtime. Note: entitlements plists must not contain XML
# comments (AMFI's parser rejects them), so the rationale lives here.
ENTITLEMENTS="$SCRIPT_DIR/Thermo.entitlements"
DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)".*/\1/' || true)"

if [ -n "$DEV_ID" ]; then
    echo "  signing with: $DEV_ID (hardened runtime + timestamp)"
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" --sign "$DEV_ID" "$BUNDLE"
    SIGN_MODE="Developer ID (notarizable)"
else
    echo "  no Developer ID certificate found — ad-hoc signing with hardened runtime"
    codesign --force --options runtime \
        --entitlements "$ENTITLEMENTS" --sign - "$BUNDLE"
    SIGN_MODE="ad-hoc + hardened runtime (not notarizable until a cert exists)"
fi

echo ""
echo "Done: $BUNDLE"
echo "  Version:       $VERSION (build $BUILD_NUMBER)"
echo "  Architectures: $(lipo -archs "$BUNDLE/Contents/MacOS/$BINARY")"
echo "  Signing:       $SIGN_MODE"
echo ""
echo "  Run:     open \"$BUNDLE\""
echo "  Release: \"$SCRIPT_DIR/release.sh\"   (build → DMG → notarize when possible)"
