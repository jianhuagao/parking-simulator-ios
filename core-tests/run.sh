#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
SWIFTC="${SWIFTC:-swiftc}"
if ! command -v "$SWIFTC" >/dev/null 2>&1; then
    echo "Swift 6 compiler not found. Install Swift or set SWIFTC to its path." >&2
    exit 127
fi
workdir=$(mktemp -d "${TMPDIR:-/tmp}/parking-core.XXXXXXXX")
trap 'rm -rf "$workdir"' EXIT
# Exercise the full seeded generator/solver matrix at release speed.
"$SWIFTC" -swift-version 6 -O Core/*.swift core-tests/main.swift -o "$workdir/tests"
LEVELS_DIR="$PWD/Resources/Levels" "$workdir/tests"
