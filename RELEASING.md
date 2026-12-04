# Releasing Thermo

Thermo ships exclusively as a direct download. Publish the versioned DMG on GitHub Releases and link that same asset from the BA Tools Thermo page. The website can use the stable GitHub asset name `Thermo.dmg`. The app is ad-hoc signed and Sparkle signs updates using its own EdDSA key.

`VERSION` sets the marketing version. The number of commits in the current history sets the Sparkle build number. Prepare the final commit before cutting a public build. Use a full checkout and confirm its build number exceeds the previous public build.

## Local release candidate

Run `./tests/run.sh` and, in a logged-in Mac session, `./tests/verify-ui.sh`. Then run `./release.sh`. It rebuilds the universal app, replaces `build/` and creates `build/Thermo-<version>.dmg`. For a local smoke test, mount the DMG, copy Thermo to an Applications folder, eject the image and open that copy. Test the menu bar temperature and both dashboard tabs.

Use the existing Sparkle key corresponding to `SUPublicEDKey` in Info.plist. The local generator reads the key from Keychain. Confirm that the script verifies the finished DMG against its appcast. On a separate Mac, test opening the downloaded app through Finder with Gatekeeper enabled.

## Publication

A push of a matching `v<VERSION>` tag starts the public release workflow. It builds from that commit, publishes the DMG and appcast as GitHub Release assets and, when CDN credentials are configured, uploads the same DMG followed by the appcast to the feed host. Ordinary branch pushes and pull requests run build checks.

Required repository or organization secrets for CI:

- `SPARKLE_ED_PRIVATE_KEY` for update signatures.

Optional secrets:

- `SENTRY_DSN` to enable the crash-reporting opt-in. `SENTRY_AUTH_TOKEN` enables symbol upload when the release environment has `sentry-cli` installed.
- `MINIO_ENDPOINT`, `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY` and `MINIO_BUCKET` for CDN upload. For a manual upload, place the DMG and then the appcast under the public `https://cdn.batools.online/thermo/` prefix.

After publication, fetch the versioned DMG and `https://cdn.batools.online/thermo/appcast.xml` anonymously. Test the downloaded app on a clean Mac with Gatekeeper enabled. From a build with a smaller build number and the same update key, use **Check for Updates…** and verify that the new build launches.
