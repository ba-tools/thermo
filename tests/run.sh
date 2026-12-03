#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d -t thermo-tests)"
trap 'rm -rf "$TEST_BUILD"' EXIT
swiftc -O -warnings-as-errors -parse-as-library -framework IOKit \
    "$ROOT/SensorReader.swift" "$ROOT/SensorManager.swift" "$ROOT/tests/SensorTests.swift" \
    -o "$TEST_BUILD/SensorTests"
"$TEST_BUILD/SensorTests"
