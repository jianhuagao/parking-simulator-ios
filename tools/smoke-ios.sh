#!/bin/bash
# Run on an ephemeral macOS runner. Create a device so the test never
# installs over a developer's existing simulator data.
set -euo pipefail
cd "$(dirname "$0")/.."
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
choices = [r for r in json.load(sys.stdin)["runtimes"]
           if r["isAvailable"] and ".iOS-" in r["identifier"]
           and int(r["version"].split(".")[0]) >= 26]
print(max(choices, key=lambda r: tuple(map(int, r["version"].split("."))))["identifier"])')
device=$(xcrun simctl create "Parking CI" com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
trap 'xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
xcodebuild -quiet build -project ParkingSimulator.xcodeproj \
  -scheme ParkingSimulator -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/Build/Products/Debug-iphonesimulator/ParkingSimulator.app
bundle=app.parking.simulator.ios
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
sleep 8
xcrun simctl io "$device" screenshot build/home.png
# Fails if the application died during deferred loading.
xcrun simctl terminate "$device" "$bundle"

for scene in challenges drive dual; do
  flags=(-showChallenges)
  if [[ "$scene" != challenges ]]; then flags+=(-driveSeed); fi
  if [[ "$scene" == dual ]]; then flags+=(-dualCamera); fi
  xcrun simctl launch "$device" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN "${flags[@]}"
  sleep 10
  xcrun simctl io "$device" screenshot "build/$scene.png"
  xcrun simctl terminate "$device" "$bundle"
done
