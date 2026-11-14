#!/bin/bash
set -euo pipefail

# Fetches the Sentry Cocoa SDK (static xcframework) into ./vendor, pinned to a
# specific version, and slims it to the macOS slice. The vendor/ directory is
# git-ignored; build.sh runs this automatically when the framework is missing.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SENTRY_VERSION="9.20.0"
VENDOR="$SCRIPT_DIR/vendor"
SLICE="macos-arm64_arm64e_x86_64"
FRAMEWORK="$VENDOR/Sentry.xcframework/$SLICE/Sentry.framework"

if [ -d "$FRAMEWORK" ]; then
    echo "Sentry $SENTRY_VERSION already vendored."
    exit 0
fi

echo "Fetching Sentry $SENTRY_VERSION (static xcframework)..."
mkdir -p "$VENDOR"
TMP="$(mktemp -d)"
curl -fSL --max-time 300 -o "$TMP/Sentry.xcframework.zip" \
    "https://github.com/getsentry/sentry-cocoa/releases/download/${SENTRY_VERSION}/Sentry.xcframework.zip"
rm -rf "$VENDOR/Sentry.xcframework"
unzip -q "$TMP/Sentry.xcframework.zip" -d "$VENDOR"
rm -rf "$TMP"

# Keep only the macOS slice (this app is macOS-only)
( cd "$VENDOR/Sentry.xcframework" && rm -rf ios-* tvos-* watchos-* xros-* )

echo "Vendored: $FRAMEWORK"
