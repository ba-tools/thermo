# Releasing Thermo

GitHub Releases hosts the installer and Sparkle update feed. The BA Tools website can keep one Download URL across versions, `https://github.com/ba-tools/thermo/releases/latest/download/Thermo.dmg`. Thermo reads `appcast.xml` from the same latest release. Each entry points to a DMG on a specific version tag so the downloaded bytes match its signature.

## Prepare and test a candidate

Set the marketing version in `VERSION`. The number of commits in the current history sets the Sparkle build number. Use a full checkout and build from the final commit. Confirm its build number exceeds the previous public build.

Run `./tests/run.sh` and, in a logged-in Mac session, `./tests/verify-ui.sh`. Run `./release.sh` on the signing Mac. It replaces `build/`, builds the universal app and signs its update with the Keychain key matching `SUPublicEDKey`. It verifies the signature, version and GitHub URLs and produces three release assets:

- `Thermo-<version>.dmg` is the signed download named in the feed.
- `Thermo.dmg` is the same installer under the website's permanent filename.
- `appcast.xml` tells Sparkle which build is available and provides its signature.

For a smoke test, mount the DMG, copy Thermo to Applications, eject the image and launch the installed copy. Test the menu bar temperature and both dashboard tabs. The app ships ad-hoc signed. The README covers first-launch approval.

## Publish a locally signed build

After release approval, push the tested commit to main. Create and push its matching tag. From that checkout, publish the three verified files together:

```sh
version="$(cat VERSION)"
git tag "v$version" HEAD
git push origin "refs/tags/v$version"
gh release create "v$version" --verify-tag --latest --title "Thermo $version" \
  --generate-notes "build/Thermo-$version.dmg" build/Thermo.dmg build/appcast.xml
```

This path keeps the private signing key on the Mac. With no signing secret configured, tag CI checks the tag and runs sensor tests. It leaves asset publication to the command above.

## Publish with automated signing

To have GitHub build and publish instead, configure the Actions secret `SPARKLE_ED_PRIVATE_KEY` with the existing matching key. Pushing a matching version tag then runs the release workflow and publishes the three assets. Use only one publication method per release. Optional `SENTRY_DSN` enables the crash-reporting opt-in and `SENTRY_AUTH_TOKEN` enables symbol upload if the runner has `sentry-cli`.

## Verify the public download

Fetch the stable Download URL and the latest appcast anonymously. Follow the versioned DMG link in the feed and compare the downloaded bytes with the signed candidate. Open a fresh download through Finder with Gatekeeper enabled. From an older build configured for the GitHub feed, choose **Check for Updates…**, install the update and confirm that the new build launches. Pre-release installations configured for the former feed need one manual install.
