# Changelog

All notable changes to Thermo, written for everyone (not just developers).
Newest version at the top.

Version numbers below 1.0 are pre-release. Version 1.0.0 is the first
public direct download.

## [1.0.1](https://github.com/ba-tools/thermo/releases/tag/v1.0.1) · 2026-12-24

- Hover over the menu bar temperature to see what it measures in Celsius or Fahrenheit, or to check if no reading is available.

## [1.0.0](https://github.com/ba-tools/thermo/releases/tag/v1.0.0) — 2026-12-04

- Downloads and automatic updates use GitHub Releases.
- About includes the project links and offline MIT license. Launch at Login now reports the macOS registration state and any error.
- First public release of the menu bar monitor and sensor dashboard.
- Added installation and source-build instructions and the MIT licence.

## [0.7.0] — Lower power use and clearer tabs

- Fixed Overview and Advanced tab contrast in light mode using the native segmented control.
- Removed the continuous status-dot animation, including its work after the dashboard closes.
- The menu bar now reads only die sensors while closed, and skips image/text updates when their displayed values are unchanged.
- Unresponsive sensors are retried less often, with automatic recovery and rediscovery after wake.
- Refresh requests are coalesced, and sleep/display/session suspension stops obsolete work.
- Added an optional Energy Saver setting: at least 10 seconds between polls while closed, on battery, in Low Power Mode, or under thermal pressure.
- Crash reports no longer run the optional app-hang heartbeat. Hidden dashboard updates and repeated sensor metadata/layout work have been reduced.
- Preferences and launch-at-login intent migrate from the older `com.mohsin.thermo` installation.

## [0.6.1] — Release tooling

- Internal only (no change to the app itself): added automated build checks and
  a one-command release pipeline (build → sign → notarize → auto-update feed) so
  future versions ship reliably.

## [0.6.0] — Automatic updates

- Thermo can now keep itself up to date. A "Check for Updates…" item was added
  to the gear menu, and it also checks for new versions in the background.
- Updates are cryptographically signed, so only genuine Thermo updates can ever
  be installed.

## [0.5.0] — Crash reporting

- Added optional crash reporting so bugs can be found and fixed. It stays off
  until you turn it on, asks your permission the first time, and can be toggled
  anytime from the gear menu.
- No personal data and no temperature readings are ever collected — only crash
  details, and only if you opt in.
- Updated the app's privacy label to reflect this.

## [0.4.0] — Ready-to-sign release build

- The app now builds for both Intel and Apple silicon in a single universal binary. Sensor availability depends on the Mac.
- Built with Apple's security hardening turned on, as required for a trusted,
  notarized release.
- Includes a privacy label declaring the app collects no data and doesn't
  track you.
- New one-command packaging that produces a ready-to-install disk image (DMG).
  Signing it for distribution to other Macs just needs your Apple Developer
  account — everything else is wired up and switches on automatically.

## [0.3.0] — Power & polish

- The menu bar keeps showing live temperature continuously, updating at the
  refresh rate you pick in Settings.
- Gentler on battery without slowing those updates: the app lets macOS group its
  temperature checks together, and it pauses checking only while your Mac's
  display is asleep (nothing is visible then), resuming instantly on wake.
- Opening the window instantly refreshes the readings.
- Faster, lighter sensor processing (names and categories are figured out once
  and remembered instead of every time).
- Clearer message when no sensors are available, explaining what happened.

## [0.2.0] — Foundation

- Temperature checks now happen quietly in the background, so opening the menu
  and the popover always feels smooth and never stutters.
- The app is gentler on your battery: it lets macOS group its wake-ups together
  instead of waking the chip on a strict clock.
- Added behind-the-scenes activity logs so problems can be diagnosed quickly if
  anything ever goes wrong.
- More robust readings — the app won't crash if the system briefly returns
  unexpected sensor data.
- Renamed the app's internal identity to `org.batools.thermo`, getting ready for
  a signed, trusted public release.

## [0.1.0] — Baseline

- First working version: a menu-bar temperature monitor for Apple Silicon Macs.
- Shows CPU / GPU, device, storage, and battery temperatures at a glance.
- Adjustable refresh rate, switch between °C and °F, and launch-at-login.
