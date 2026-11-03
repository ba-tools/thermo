# Changelog

All notable changes to Thermo, written for everyone (not just developers).
Newest version at the top.

Version numbers below 1.0 are pre-release. Version 1.0 will be the first
properly signed, notarized public release.

## [0.2.0] — Foundation (in testing)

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
