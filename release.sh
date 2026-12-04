#!/bin/bash
set -euo pipefail

# Build a distributable release: universal .app → DMG, notarized + stapled when
# an Apple Developer account (certificate + notarytool credentials) is available.
#
# To enable notarization, provide credentials via EITHER:
#   NOTARY_PROFILE=<name>                     # from `xcrun notarytool store-credentials`
# OR:
#   NOTARY_APPLE_ID, NOTARY_TEAM_ID, NOTARY_PASSWORD   # app-specific password
# and have a "Developer ID Application" certificate in your keychain.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Thermo"
BUILD="$SCRIPT_DIR/build"
BUNDLE="$BUILD/$APP_NAME.app"
VERSION="$(cat "$SCRIPT_DIR/VERSION")"
DMG="$BUILD/$APP_NAME-$VERSION.dmg"

# 1. Build + sign the app
"$SCRIPT_DIR/build.sh"

# 1b. Upload debug symbols to Sentry so crash reports show function names/lines.
#     Needs sentry-cli plus SENTRY_AUTH_TOKEN / SENTRY_ORG / SENTRY_PROJECT.
if command -v sentry-cli >/dev/null 2>&1 \
    && [ -n "${SENTRY_AUTH_TOKEN:-}" ] && [ -n "${SENTRY_ORG:-}" ] && [ -n "${SENTRY_PROJECT:-}" ]; then
    echo "Uploading dSYMs to Sentry ($SENTRY_ORG/$SENTRY_PROJECT)..."
    sentry-cli debug-files upload --org "$SENTRY_ORG" --project "$SENTRY_PROJECT" "$BUILD/$APP_NAME.dSYM"
else
    echo "Skipping Sentry dSYM upload — set SENTRY_AUTH_TOKEN/SENTRY_ORG/SENTRY_PROJECT"
    echo "  and install sentry-cli (brew install getsentry/tools/sentry-cli) to enable."
fi

# 2. Decide whether notarization is possible
notarize() {
    local target="$1"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$target" --keychain-profile "$NOTARY_PROFILE" --wait
    else
        xcrun notarytool submit "$target" \
            --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" \
            --password "$NOTARY_PASSWORD" --wait
    fi
}

HAVE_CERT=0
security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application" && HAVE_CERT=1

HAVE_CREDS=0
if [ -n "${NOTARY_PROFILE:-}" ] || { [ -n "${NOTARY_APPLE_ID:-}" ] && [ -n "${NOTARY_TEAM_ID:-}" ] && [ -n "${NOTARY_PASSWORD:-}" ]; }; then
    HAVE_CREDS=1
fi

CAN_NOTARIZE=0
[ "$HAVE_CERT" = "1" ] && [ "$HAVE_CREDS" = "1" ] && CAN_NOTARIZE=1

# 3. Notarize + staple the app (before packaging)
if [ "$CAN_NOTARIZE" = "1" ]; then
    echo "Notarizing app bundle..."
    # notarytool accepts a ZIP, flat package or DMG as its submission.
    ditto -c -k --keepParent "$BUNDLE" "$BUILD/Thermo-notary.zip"
    notarize "$BUILD/Thermo-notary.zip"
    rm "$BUILD/Thermo-notary.zip"
    xcrun stapler staple "$BUNDLE"
fi

# 4. Build the DMG (app + drag-to-Applications shortcut)
echo "Creating DMG..."
rm -f "$DMG"
STAGING="$(mktemp -d)"
cp -R "$BUNDLE" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" \
    -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"

# 5. Notarize + staple the DMG so the download itself passes Gatekeeper
if [ "$CAN_NOTARIZE" = "1" ]; then
    echo "Notarizing DMG..."
    DEV_ID="$(codesign -dv --verbose=4 "$BUNDLE" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)/\1/p')"
    codesign --sign "$DEV_ID" --timestamp --identifier org.batools.thermo.dmg "$DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    echo ""
    echo "✅ Release ready (signed, notarized, stapled): $DMG"
else
    echo ""
    echo "⚠️  DMG built but NOT notarized: $DMG"
    echo "    It runs on this Mac, but Gatekeeper will block it on other Macs."
    echo ""
    echo "    To ship a real release you need your Apple Developer account. Then:"
    echo "      1. Install a 'Developer ID Application' certificate in your keychain."
    echo "      2. Store notarization credentials once:"
    echo "           xcrun notarytool store-credentials thermo-notary \\"
    echo "             --apple-id <apple-id> --team-id <TEAMID> --password <app-specific-password>"
    echo "      3. Re-run:  NOTARY_PROFILE=thermo-notary \"$SCRIPT_DIR/release.sh\""
    echo "    build.sh auto-detects the certificate; this script then notarizes + staples."
fi

# 6. Generate the Sparkle appcast (signs the DMG with your EdDSA key from the
#    login Keychain). Upload the DMG + appcast.xml to the SUFeedURL host.
SPARKLE_BIN="$SCRIPT_DIR/vendor/Sparkle-2.9.4/bin"
if [ -x "$SPARKLE_BIN/generate_appcast" ]; then
    echo ""
    echo "Generating Sparkle appcast..."
    if [ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
        # CI / non-interactive: read the EdDSA key from the env secret via stdin.
        echo "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_BIN/generate_appcast" \
            --ed-key-file - \
            --download-url-prefix "https://cdn.batools.online/thermo/" \
            "$BUILD"
    else
        # Local: read the key from the login Keychain (one-time "Always Allow").
        "$SPARKLE_BIN/generate_appcast" \
            --download-url-prefix "https://cdn.batools.online/thermo/" \
            "$BUILD"
    fi
    swift "$SCRIPT_DIR/tests/verify-update.swift" "$BUILD"
    echo "  appcast: $BUILD/appcast.xml"
    echo "  → Publish by uploading $DMG and $BUILD/appcast.xml to"
    echo "    https://cdn.batools.online/thermo/ (the SUFeedURL host)."
else
    echo "Skipping appcast generation (run vendor.sh to fetch Sparkle tools)."
fi
