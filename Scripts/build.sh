#!/bin/bash
# Build locally using the active Xcode toolchain. No network, package registry or administrator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
arch="$(uname -m)"
case "$arch" in
    arm64|x86_64) ;;
    *) echo "Unsupported build architecture: $arch" >&2; exit 1 ;;
esac
if [[ "$(id -u)" == "0" ]]; then echo "Run as your regular account, without sudo." >&2; exit 1; fi
mkdir -p .build/local/modules dist
output="$PWD/dist/LumaSweep.app"
if [[ -e "$output" || -L "$output" ]]; then
    echo "Move the existing dist/LumaSweep.app aside before rebuilding." >&2
    exit 1
fi
staging="$(mktemp -d "$PWD/.build/bundle.XXXXXX")"
app="$staging/LumaSweep.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/"
bash Scripts/icon.sh
cp Resources/Icon.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -parse-as-library \
    -module-cache-path "$PWD/.build/local/modules" -target "$arch-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" Sources/LumaSweep/*.swift \
    -o "$app/Contents/MacOS/LumaSweep"
codesign --force --sign - --timestamp=none --options runtime "$app"
codesign --verify --deep --strict --verbose=2 "$app"
mv "$app" "$output"
rmdir "$staging"
echo "Built $output ($arch)"
