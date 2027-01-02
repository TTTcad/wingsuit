#!/bin/bash
# Builds and runs the unit tests for the core logic, in four parts side by side.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -Onone -target arm64-apple-macos14.0 \
    -module-name WingsuitCheck \
    -o build/wingsuit-check \
    Sources/Core/*.swift Tests/*.swift
parts=()
for part in 1 2 3 4; do
    ./build/wingsuit-check "$part/4" &
    parts+=($!)
done
failed=0
for part in "${parts[@]}"; do wait "$part" || failed=1; done
exit $failed
