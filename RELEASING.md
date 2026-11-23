# Releasing Thermo

Two ways to cut a release: **locally** (your Mac) or via **CI** (push a tag,
GitHub Actions does it). Both run the same `build.sh` / `release.sh`.

## One-time setup

You need an **Apple Developer account** (`batool@ideanub.com`) plus:

1. **Developer ID Application certificate** installed in your login Keychain
   (Xcode → Settings → Accounts, or the Developer portal). `build.sh` auto-detects
   it; without it you get an ad-hoc build that only runs on your Mac.
2. **Notarization app-specific password** — create at appleid.apple.com, then
   either store a profile once:
   ```
   xcrun notarytool store-credentials thermo-notary \
     --apple-id batool@ideanub.com --team-id <TEAMID> --password <app-specific-pw>
   ```
   or pass `NOTARY_APPLE_ID` / `NOTARY_TEAM_ID` / `NOTARY_PASSWORD` as env vars.
3. **Sparkle EdDSA key** — already generated (private key in your login Keychain,
   public key is in `Info.plist` as `SUPublicEDKey`). First `release.sh` run
   prompts once for Keychain access — click **Always Allow**.
4. **Sentry auth token** (optional, for crash symbolication): a token with
   `project:releases` scope. Set `SENTRY_AUTH_TOKEN` and install `sentry-cli`.
5. **Hosting** for the Sparkle feed at `https://cdn.batools.online/thermo/`
   (your MinIO). The app checks that URL for `appcast.xml`.

## Local release

```
# bump the version first
echo "0.7.0" > VERSION

# with a stored notary profile:
NOTARY_PROFILE=thermo-notary ./release.sh
# …or with direct credentials:
NOTARY_APPLE_ID=batool@ideanub.com NOTARY_TEAM_ID=<TEAMID> NOTARY_PASSWORD=<pw> ./release.sh
```

This builds a universal, hardened, **notarized + stapled** DMG and a signed
`appcast.xml` in `build/`. Then **upload `build/Thermo-<v>.dmg` and
`build/appcast.xml` to `cdn.batools.online/thermo/`** to publish the update.

## CI release (GitHub Actions)

Push a version tag and `.github/workflows/release.yml` does everything
(build → sign → notarize → dSYM upload → appcast → GitHub Release → CDN upload):

```
git tag -a v0.7.0 -m "v0.7.0" && git push origin v0.7.0
```

`.github/workflows/ci.yml` also builds on every push/PR to catch breakage early.

### Required GitHub Actions secrets

| Secret | What it is |
|---|---|
| `APPLE_DEV_ID_CERT_P12_BASE64` | `base64` of your exported "Developer ID Application" `.p12` |
| `APPLE_DEV_ID_CERT_PASSWORD` | password for that `.p12` |
| `APPLE_NOTARY_APPLE_ID` | `batool@ideanub.com` |
| `APPLE_NOTARY_TEAM_ID` | your Apple Team ID |
| `APPLE_NOTARY_PASSWORD` | notarization app-specific password |
| `SPARKLE_ED_PRIVATE_KEY` | EdDSA private key (Keychain Access → export `ed25519`) |
| `SENTRY_DSN` | (optional) baked into the build |
| `SENTRY_AUTH_TOKEN` | (optional) for dSYM upload |
| `MINIO_ENDPOINT` / `MINIO_ACCESS_KEY` / `MINIO_SECRET_KEY` / `MINIO_BUCKET` | (optional) to publish to the CDN |

Until these exist, CI still runs the ad-hoc **build check** (`ci.yml`); the
release job needs at least the Apple secrets to produce a distributable DMG.
