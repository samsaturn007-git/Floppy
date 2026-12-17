#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
swift build -c "$config"
bin=$(swift build -c "$config" --show-bin-path)
destination=${FLOPPY_DIST:-"$PWD/dist"}
app="$destination/Floppy.app"
mkdir -p "$app/Contents/"{Resources,MacOS} .build/art/Floppy.iconset
swift Scripts/Artwork.swift .build/art
iconutil -c icns .build/art/Floppy.iconset
cp .build/art/Floppy.icns Sources/Floppy/Resources/FloppyBird.png "$app/Contents/Resources/"
cp "$bin/Floppy" "$app/Contents/MacOS/"
cp "$bin/floppy-recover" "$bin/floppy-agent" "$destination/"
cp "$bin/floppy-agent" "$app/Contents/MacOS/"
cp Companion/Floppy-Recovery.html "$destination/"
cp Companion/Floppy-Recovery.html "$app/Contents/Resources/"
cp Scripts/Info.plist "$app/Contents/"
codesign --force --sign - "$app/Contents/MacOS/floppy-agent"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
(cd "$destination" && shasum -a 256 Floppy.app/Contents/MacOS/Floppy floppy-recover floppy-agent Floppy-Recovery.html > SHA256SUMS)
echo "$app"
