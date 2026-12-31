#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp=$(mktemp -d "$PWD/.build/finder-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
probe="$tmp/Probe.appex"
mkdir -p "$probe/Contents/MacOS"
cat > "$probe/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.floppy.probe.provider</string>
<key>CFBundleName</key><string>Floppy Probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSExtension</key><dict>
<key>NSExtensionPointIdentifier</key><string>com.apple.fileprovider-nonui</string>
<key>NSExtensionPrincipalClass</key><string>FloppyProbe</string>
<key>NSExtensionFileProviderSupportsEnumeration</key><true/>
</dict></dict></plist>
PLIST
swiftc -application-extension -parse-as-library -Xlinker -e -Xlinker _NSExtensionMain \
    Scripts/FinderProbe/Provider.swift -o "$probe/Contents/MacOS/Probe"
codesign --force --sign - "$probe"
codesign --verify --strict "$probe"
swiftc -D PROBE_TEST -parse-as-library Scripts/FinderProbe/*.swift -o "$tmp/check"
"$tmp/check"
