#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device="${SIMULATOR_ID:-$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next(d["udid"] for runtime,rows in sorted(devices.items(), reverse=True) if ".iOS-" in runtime for d in rows if d["name"].startswith("iPhone") and d.get("isAvailable")))')}"
xcodebuild test -project FRB.xcodeproj -scheme FRB -destination "platform=iOS Simulator,id=$device,arch=arm64" -parallel-testing-enabled NO -derivedDataPath build/DerivedData

