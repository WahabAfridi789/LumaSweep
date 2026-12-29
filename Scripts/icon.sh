#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/art .build/local/modules
xcrun swiftc -module-cache-path "$PWD/.build/local/modules" Sources/LumaSweep/Artwork.swift Scripts/Icon.swift -o .build/art/draw
.build/art/draw .build/art/Icon.png
for px in 16 32 64 128 256 512 1024; do
    sips -z "$px" "$px" .build/art/Icon.png --out ".build/art/$px.png" >/dev/null
done
xcrun swift -module-cache-path "$PWD/.build/local/modules" Scripts/PackIcon.swift
