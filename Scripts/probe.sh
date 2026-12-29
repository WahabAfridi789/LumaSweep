#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/local/modules .build/probes
app="$(mktemp -d "$PWD/.build/probes/session.XXXXXX")/LumaMotion.app"
mkdir -p "$app/Contents/MacOS"
sed 's/local.lumasweep.mac/local.lumasweep.motionprobe/g;s/LumaSweep/LumaMotion/g' Resources/Info.plist > "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -parse-as-library -D LUMA_PROBE \
    -module-cache-path "$PWD/.build/local/modules" -target "$(uname -m)-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" Sources/LumaSweep/*.swift Diagnostics/MotionProbe.swift \
    -o "$app/Contents/MacOS/LumaMotion"
codesign --force --sign - --timestamp=none --options runtime "$app"
codesign --verify --deep --strict "$app"
echo "$app"
