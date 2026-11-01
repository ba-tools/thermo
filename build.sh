#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Thermo"
BINARY="Thermo"
BUILD="$SCRIPT_DIR/build"
BUNDLE="$BUILD/$APP_NAME.app"

echo "Building $APP_NAME..."

# Clean previous build
rm -rf "$BUILD"
mkdir -p "$BUILD"

# Compile Swift sources
swiftc \
    -parse-as-library \
    -target arm64-apple-macos13.0 \
    -sdk "$(xcrun --show-sdk-path)" \
    -framework SwiftUI \
    -framework AppKit \
    -framework IOKit \
    -framework ServiceManagement \
    -O \
    -o "$BUILD/$BINARY" \
    "$SCRIPT_DIR"/TempMonitorApp.swift \
    "$SCRIPT_DIR"/SensorManager.swift \
    "$SCRIPT_DIR"/DashboardView.swift \
    "$SCRIPT_DIR"/SettingsView.swift

# Create .app bundle
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"
cp "$BUILD/$BINARY" "$BUNDLE/Contents/MacOS/"
cp "$SCRIPT_DIR/Info.plist" "$BUNDLE/Contents/"

# Copy icon
cp "$SCRIPT_DIR/Thermo.icns" "$BUNDLE/Contents/Resources/"

# Ad-hoc code sign
codesign --force --sign - "$BUNDLE"

echo ""
echo "Done: $BUNDLE"
echo ""
echo "  Run:     open \"$BUNDLE\""
echo "  Install: cp -r \"$BUNDLE\" /Applications/"
