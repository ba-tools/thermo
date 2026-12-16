# Thermo

by [BA Tools](https://batools.org/)

Thermo shows the hottest available CPU or GPU die reading in your Mac’s menu bar. Click the temperature to open the dashboard. Overview summarizes temperatures by component. Advanced lists the individual sensors that macOS exposes, which can include the processor, graphics, battery and storage. The gear menu controls units, refresh rate, Energy Saver and launch at login.

![Thermo’s Overview dashboard showing CPU/GPU, storage and battery temperatures on an M4 Pro MacBook Pro.](docs/images/thermo-dashboard.png)

## Requirements

Thermo targets macOS 13 Ventura or later and builds as a universal app for Apple silicon and Intel. Live sensor readings have been verified on an M4 Pro MacBook Pro. Intel sensor readings are unverified. Thermo uses undocumented IOKit interfaces, so the available readings can vary with the hardware and macOS version. A dash in the menu bar means no die temperature is available.

## Install

[Download the latest Thermo DMG](https://github.com/ba-tools/thermo/releases/latest/download/Thermo.dmg). Open it, drag Thermo to Applications, eject the disk image and launch Thermo from Applications. Look for the temperature in the menu bar. Thermo has no Dock icon. Choose **Check for Updates…** in the gear menu to get updates from GitHub Releases.

The direct download is ad-hoc signed and has no Apple notarization ticket. If macOS blocks first launch, check that you downloaded Thermo from its official release. For an app you trust, Apple describes the per-app **Open Anyway** option in [its Gatekeeper guide](https://support.apple.com/en-us/102445).

## Build from source

Use a Mac with full Xcode installed and selected as the active developer directory. This build was tested with Xcode 27.2. The first build needs an internet connection to fetch the pinned Sentry and Sparkle frameworks.

```sh
git clone https://github.com/ba-tools/thermo.git
cd thermo
./tests/run.sh
./build.sh
open build/Thermo.app
```

The build script replaces the contents of `build/`. With no Developer ID Application identity installed, it signs the app ad hoc for local use. Source builds leave crash reporting inactive unless the builder supplies a Sentry DSN. In configured builds, sending crash reports requires opt-in.

See the [test instructions](tests/README.md) for the dashboard checks and the [release guide](RELEASING.md) for DMG packaging and signed updates.

## Help and contributing

Found a bug or have an idea? See [CONTRIBUTING.md](CONTRIBUTING.md). Please report security problems privately, as [SECURITY.md](SECURITY.md) describes.

## Licence

Thermo is available under the [MIT License](LICENSE). Copyright © 2026 BA Tools.
