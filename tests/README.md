Run `./tests/run.sh` for hardware-free sensor and scheduling regression checks. The script compiles an optimized test executable with warnings treated as errors and removes it afterward. CI runs these checks before building both release architectures.

Run `./tests/verify-ui.sh /tmp/thermo-ui-validation` in a macOS GUI session for native UI verification. It opens a temporary window with deterministic sensor values, exercises both native segmented tabs, checks their labels and enabled state, and saves light/dark PNG renders. It uses offscreen AppKit rendering with an opaque window background, so the display may be asleep. No Sentry or Sparkle services start in this test. The temporary test executable is removed after the window closes.

The UI check does not change the installed Thermo app or its preferences. Sensor tests use and remove a unique UserDefaults suite.
