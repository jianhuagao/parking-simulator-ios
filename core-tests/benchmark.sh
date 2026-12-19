#!/bin/sh
# Optional argument: a second checkout's Core directory to compare with.
set -eu
cd "$(dirname "$0")/.."
workdir=$(mktemp -d "${TMPDIR:-/tmp}/parking-bench.XXXXXXXX")
trap 'rm -rf "$workdir"' EXIT
measure() {
    echo "Measuring $1"
    "${SWIFTC:-swiftc}" -swift-version 6 -O -whole-module-optimization \
        "$1"/*.swift core-tests/benchmark/main.swift -o "$workdir/bench"
    "$workdir/bench"
}
if [ "$#" -gt 0 ]; then measure "$1"; fi
measure Core
