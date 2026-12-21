#!/bin/bash
# Builds and runs the unit tests for the core logic.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -Onone -target arm64-apple-macos14.0 \
    -module-name WingsuitCheck \
    -o build/wingsuit-check \
    Sources/Core/*.swift Tests/main.swift
./build/wingsuit-check
