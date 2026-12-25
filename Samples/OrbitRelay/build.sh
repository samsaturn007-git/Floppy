#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
folder="${1:-$PWD/../../dist/Orbit Relay}"
app="$folder/Orbit Relay.app"
mkdir -p "$app/Contents/MacOS" "$folder/Levels"
cp Levels/*.txt "$folder/Levels/"
xcrun swift Sky.swift "$folder/Levels"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for cpu in arm64 x86_64; do
    xcrun swiftc -target "$cpu-apple-macosx26.2" -O -parse-as-library OrbitRelay.swift -o "$work/$cpu"
done
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$app/Contents/MacOS/OrbitRelay"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.floppy.OrbitRelay</string>
<key>CFBundleExecutable</key><string>OrbitRelay</string>
<key>CFBundleName</key><string>Orbit Relay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>NSNetworkVolumesUsageDescription</key><string>Orbit Relay reads maps and sky textures from the selected game's Levels folder.</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict></array></dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
