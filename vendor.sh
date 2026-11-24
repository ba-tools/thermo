#!/bin/bash
set -euo pipefail

# Fetches third-party binary dependencies into ./vendor (git-ignored), pinned to
# specific versions. build.sh runs this automatically when they're missing.
#   - Sentry Cocoa SDK (static xcframework)  → crash reporting
#   - Sparkle                                → auto-updates (OTA)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VENDOR="$SCRIPT_DIR/vendor"
mkdir -p "$VENDOR"

# --- Sentry -----------------------------------------------------------------
SENTRY_VERSION="9.20.0"
SENTRY_SLICE="macos-arm64_arm64e_x86_64"
SENTRY_FW="$VENDOR/Sentry.xcframework/$SENTRY_SLICE/Sentry.framework"

if [ -d "$SENTRY_FW" ]; then
    echo "Sentry $SENTRY_VERSION already vendored."
else
    echo "Fetching Sentry $SENTRY_VERSION (static xcframework)..."
    TMP="$(mktemp -d)"
    curl -fSL --max-time 300 -o "$TMP/Sentry.xcframework.zip" \
        "https://github.com/getsentry/sentry-cocoa/releases/download/${SENTRY_VERSION}/Sentry.xcframework.zip"
    rm -rf "$VENDOR/Sentry.xcframework"
    unzip -q "$TMP/Sentry.xcframework.zip" -d "$VENDOR"
    rm -rf "$TMP"
    ( cd "$VENDOR/Sentry.xcframework" && rm -rf ios-* tvos-* watchos-* xros-* )
    echo "Vendored: $SENTRY_FW"
fi

# --- Sparkle ----------------------------------------------------------------
SPARKLE_VERSION="2.9.4"
SPARKLE_DIR="$VENDOR/Sparkle-$SPARKLE_VERSION"

if [ -d "$SPARKLE_DIR/Sparkle.framework" ]; then
    echo "Sparkle $SPARKLE_VERSION already vendored."
else
    echo "Fetching Sparkle $SPARKLE_VERSION..."
    TMP="$(mktemp -d)"
    curl -fSL --max-time 300 -o "$TMP/Sparkle.tar.xz" \
        "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
    rm -rf "$SPARKLE_DIR"
    mkdir -p "$SPARKLE_DIR"
    tar -xJf "$TMP/Sparkle.tar.xz" -C "$SPARKLE_DIR"
    rm -rf "$TMP"
    # Slim: keep the framework + the code-signing/appcast tools
    ( cd "$SPARKLE_DIR" && rm -rf "Sparkle Test App.app" Symbols )
    echo "Vendored: $SPARKLE_DIR/Sparkle.framework"
fi
