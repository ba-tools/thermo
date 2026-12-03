#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UI_BUILD="$(mktemp -d -t thermo-ui)"
trap 'rm -rf "$UI_BUILD"' EXIT
OUTPUT="${1:-$ROOT/build/ui-validation}"
mkdir -p "$OUTPUT"
swiftc -O -warnings-as-errors -parse-as-library -framework IOKit -framework SwiftUI -framework AppKit -framework ServiceManagement \
    "$ROOT/SensorReader.swift" "$ROOT/SensorManager.swift" "$ROOT/DashboardView.swift" "$ROOT/SettingsView.swift" \
    "$ROOT/tests/UIValidation.swift" -o "$UI_BUILD/UIValidation"
"$UI_BUILD/UIValidation" "$OUTPUT"
