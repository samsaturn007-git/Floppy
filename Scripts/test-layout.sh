#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product Floppy
bin=$(swift build --show-bin-path)
work=$(mktemp -d "$PWD/.build/layout.XXXXXX")
trap 'rm -rf "$work"' EXIT
fixture="$work/LayoutChecks.app/Contents"
mkdir -p "$fixture"/{MacOS,Resources}
cp Sources/Floppy/Resources/*.jpg Sources/Floppy/Resources/{FloppyBird.png,GoogleLight.png,GoogleDark.png,Microsoft.svg} Companion/Floppy-Recovery.html "$fixture/Resources/"
xcrun swiftc -j 6 -swift-version 5 -package-name floppy -module-name Floppy -D LAYOUT_CHECKS \
    -parse-as-library -I "$bin" "$bin/Core.o" "$bin/ReleaseRead.o" \
    Sources/Floppy/*.swift Scripts/LayoutChecks.swift -o "$fixture/MacOS/LayoutChecks"
"$fixture/MacOS/LayoutChecks"
