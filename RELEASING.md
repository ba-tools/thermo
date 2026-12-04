# Releasing Thermo

Thermo ships exclusively as a direct download. Publish the versioned DMG on GitHub Releases and link that same asset from the BA Tools Thermo page. Developer ID signing and Apple notarization let Gatekeeper verify the downloaded app. Sparkle verifies subsequent updates.

`VERSION` sets the marketing version. The number of commits in the current history sets the Sparkle build number. Prepare the final commit before cutting a public build. Use a full checkout and confirm its build number exceeds the previous public build.

## Local release candidate

Run `./tests/run.sh` and, in a logged-in Mac session, `./tests/verify-ui.sh`. Then run `./release.sh`. It rebuilds the universal app, replaces `build/` and creates `build/Thermo-<version>.dmg`. For a local smoke test, mount the DMG, copy Thermo to an Applications folder, eject the image and open that copy. Test the menu bar temperature and both dashboard tabs.

A Mac without a Developer ID Application identity produces a locally testable ad-hoc app. The tag-triggered release workflow requires the signed, notarized build below so Gatekeeper can verify a download on first launch. Sparkle signs the update separately with its EdDSA key. If that key is unavailable, the DMG can still be tested locally.

## Sign and notarize for public distribution

1. Install the release team's Developer ID Application certificate and private key in the signing keychain. Check `security find-identity -v -p codesigning`.
2. Store the team's notarization credentials interactively with `xcrun notarytool store-credentials thermo-notary`.
3. Use the existing Sparkle private key corresponding to `SUPublicEDKey` in `Info.plist`. Local Sparkle tools use the login keychain. CI reads the key from the secret named below.
4. Run `NOTARY_PROFILE=thermo-notary ./release.sh`. The script signs the app, submits a ZIP of it to Apple, staples the app, packages and signs the DMG, then submits and staples the DMG. Sparkle generates `build/appcast.xml` from the finished DMG. The script verifies the enclosure against the app’s embedded public key and checks its URL, length, version and minimum macOS version.

Check the finished files before publishing:

```sh
dmg="build/Thermo-$(cat VERSION).dmg"
codesign --verify --deep --strict build/Thermo.app
xcrun stapler validate build/Thermo.app
xcrun stapler validate "$dmg"
spctl -a -t execute build/Thermo.app
spctl -a -t open --context context:primary-signature "$dmg"
```

## Publication

A push of a matching `v<VERSION>` tag starts the public release workflow. It builds from that commit, publishes the DMG and appcast as GitHub Release assets and, when CDN credentials are configured, uploads the same DMG followed by the appcast to the feed host. Ordinary branch pushes and pull requests run build checks.

Required repository or organization secrets for CI:

- `APPLE_DEV_ID_CERT_P12_BASE64` and `APPLE_DEV_ID_CERT_PASSWORD` for the exported signing identity.
- `APPLE_NOTARY_APPLE_ID`, `APPLE_NOTARY_TEAM_ID` and `APPLE_NOTARY_PASSWORD` for notarization.
- `SPARKLE_ED_PRIVATE_KEY` for update signatures.

Optional secrets:

- `SENTRY_DSN` to enable the crash-reporting opt-in. `SENTRY_AUTH_TOKEN` enables symbol upload when the release environment has `sentry-cli` installed.
- `MINIO_ENDPOINT`, `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY` and `MINIO_BUCKET` for CDN upload. For a manual upload, place the DMG and then the appcast under the public `https://cdn.batools.online/thermo/` prefix.

After publication, fetch the versioned DMG and `https://cdn.batools.online/thermo/appcast.xml` anonymously. Test the downloaded app on a clean Mac with Gatekeeper enabled. From a build with a smaller build number and the same update key, use **Check for Updates…** and verify that the new build launches.
