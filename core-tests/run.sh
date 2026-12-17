#!/bin/sh
# Compile Core + tests with the local Swift toolchain and run them.
set -eu
cd "$(dirname "$0")/.."
SWIFTC="${SWIFTC:-$HOME/workspace/tools/swift-6.4.3/usr/bin/swiftc}"
"$SWIFTC" -swift-version 6 Core/*.swift core-tests/main.swift -o /tmp/parking-core-tests
LEVELS_DIR="$PWD/Resources/Levels" /tmp/parking-core-tests
