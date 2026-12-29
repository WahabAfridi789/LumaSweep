#!/bin/bash
# Produce a verified archive locally. Never replace an installed app or publish.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Expected a three-part bundle version." >&2
    exit 1
fi
if [[ "$(printenv GITHUB_REF_TYPE || true)" == tag && "$(printenv GITHUB_REF_NAME || true)" != "v$version" ]]; then
    echo "Release tag must match v$version." >&2
    exit 1
fi
grep -Fq "## $version " CHANGELOG.md || { echo "Missing release notes for $version." >&2; exit 1; }
arch="$(uname -m)"
name="LumaSweep-$version-$arch.zip"
if [[ -e "dist/$name" || -L "dist/$name" ]]; then
    echo "Move dist/$name aside before packaging." >&2
    exit 1
fi
bash Scripts/build.sh
staging="$(mktemp -d "$PWD/.build/verify.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto -c -k --norsrc --noextattr --keepParent dist/LumaSweep.app "$staging/$name"
ditto -x -k "$staging/$name" "$staging/unpacked"
app="$staging/unpacked/LumaSweep.app"
codesign --verify --deep --strict --verbose=2 "$app"
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version"
lipo -verify_arch "$arch" "$app/Contents/MacOS/LumaSweep"
mv "$staging/$name" "dist/$name"
(cd dist && shasum -a 256 "$name")
