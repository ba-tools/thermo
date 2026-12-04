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
    "$SCRIPT_DIR/SensorReader.swift"
    "$SCRIPT_DIR/DashboardView.swift"
    "$SCRIPT_DIR/SettingsView.swift"
    "$SCRIPT_DIR/Observability.swift"
    "$SCRIPT_DIR/Updater.swift"
)

# Third-party deps (git-ignored, fetched on demand by vendor.sh):
#   - Sentry: statically linked (no embedded framework, no re-signing needed).
#   - Sparkle: a DYNAMIC framework — embedded in Contents/Frameworks and
#     re-signed inside-out so it loads under the hardened runtime.
SENTRY_SLICE="$SCRIPT_DIR/vendor/Sentry.xcframework/macos-arm64_arm64e_x86_64"
SPARKLE_DIR="$SCRIPT_DIR/vendor/Sparkle-2.9.4"
if [ ! -d "$SENTRY_SLICE/Sentry.framework" ] || [ ! -d "$SPARKLE_DIR/Sparkle.framework" ]; then
    bash "$SCRIPT_DIR/vendor.sh"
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
        -F "$SPARKLE_DIR" \
        -framework Sparkle \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -g \
        -O \
        -o "$BUILD/$BINARY-$arch" \
        "${SRCS[@]}"
}

compile_slice arm64
compile_slice x86_64

echo "  creating universal binary (arm64 + x86_64)..."
lipo -create -output "$BUILD/$BINARY" "$BUILD/$BINARY-arm64" "$BUILD/$BINARY-x86_64"
rm -rf "$BUILD/$BINARY-arm64" "$BUILD/$BINARY-x86_64" \
       "$BUILD/$BINARY-arm64.dSYM" "$BUILD/$BINARY-x86_64.dSYM"

# Generate a dSYM so Sentry can symbolicate release crash reports
echo "  generating dSYM..."
dsymutil "$BUILD/$BINARY" -o "$BUILD/$APP_NAME.dSYM" 2>/dev/null || echo "  (dsymutil skipped)"

# Assemble the .app bundle
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"
cp "$BUILD/$BINARY" "$BUNDLE/Contents/MacOS/"
cp "$SCRIPT_DIR/Info.plist" "$BUNDLE/Contents/"
cp "$SCRIPT_DIR/LICENSE" "$BUNDLE/Contents/Resources/"
mkdir -p "$BUNDLE/Contents/Resources/ThirdPartyNotices"
cp "$SCRIPT_DIR/ThirdPartyNotices/Sentry-LICENSE.md" "$BUNDLE/Contents/Resources/ThirdPartyNotices/"
cp "$SPARKLE_DIR/LICENSE" "$BUNDLE/Contents/Resources/ThirdPartyNotices/Sparkle-LICENSE"
# Sentry is linked statically, so its framework resources are not copied with it.
mkdir -p "$BUNDLE/Contents/Resources/Sentry.bundle"
cp "$SENTRY_SLICE/Sentry.framework/Resources/PrivacyInfo.xcprivacy" "$BUNDLE/Contents/Resources/Sentry.bundle/"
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
DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)".*/\1/' || true)"
SIGN_ID="${DEV_ID:--}"   # Developer ID name, or "-" for ad-hoc

# Entitlements (both plists are non-sandboxed — the IOKit sensor API is
# incompatible with the App Sandbox; note AMFI rejects XML comments in these):
#   - Developer ID: re-signed Sparkle shares the app's Team ID, so library
#     validation passes → use the empty Thermo.entitlements.
#   - Ad-hoc (no Team ID): must disable library validation to load the embedded
#     Sparkle framework → Thermo-adhoc.entitlements. Dev builds only.
if [ -n "$DEV_ID" ]; then
    ENTITLEMENTS="$SCRIPT_DIR/Thermo.entitlements"
else
    ENTITLEMENTS="$SCRIPT_DIR/Thermo-adhoc.entitlements"
fi

# Embed Sparkle.framework and sign it inside-out (nested code first, then the
# framework) before signing the app. Re-signing with our own identity is what
# lets it load under the hardened runtime.
echo "  embedding + signing Sparkle.framework..."
mkdir -p "$BUNDLE/Contents/Frameworks"
cp -R "$SPARKLE_DIR/Sparkle.framework" "$BUNDLE/Contents/Frameworks/"
SPARKLE_FW="$BUNDLE/Contents/Frameworks/Sparkle.framework"
SP_SIGN=(codesign --force --options runtime)
[ -n "$DEV_ID" ] && SP_SIGN+=(--timestamp)
"${SP_SIGN[@]}" --sign "$SIGN_ID" --preserve-metadata=entitlements "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc"
"${SP_SIGN[@]}" --sign "$SIGN_ID" "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc"
"${SP_SIGN[@]}" --sign "$SIGN_ID" "$SPARKLE_FW/Versions/B/Updater.app"
"${SP_SIGN[@]}" --sign "$SIGN_ID" "$SPARKLE_FW/Versions/B/Autoupdate"
"${SP_SIGN[@]}" --sign "$SIGN_ID" "$SPARKLE_FW"

# Sign the app (outer) last.
if [ -n "$DEV_ID" ]; then
    echo "  signing app with: $DEV_ID (hardened runtime + timestamp)"
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" --sign "$DEV_ID" "$BUNDLE"
    SIGN_MODE="Developer ID (notarizable)"
else
    echo "  no Developer ID certificate found — ad-hoc signing app with hardened runtime"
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
