#!/bin/bash
# Exercise the actual distribution compile flag and main-bundle resources, without any signing key.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M9_LOW_PRIORITY:-} != 1 ]]; then
    export FLOPPY_M9_LOW_PRIORITY=1
    exec /usr/bin/nice -n 19 /usr/sbin/taskpolicy -b -c utility /bin/bash "$PWD/Scripts/test-m9-stages.sh"
fi
mkdir -p .build
work=$(mktemp -d "$PWD/.build/m9-stages.XXXXXX")
trap 'rm -rf "$work"' EXIT
flags=(--scratch-path "$work/out" -Xswiftc -DFLOPPY_DISTRIBUTION)
swift build -j 2 "${flags[@]}" --target Core
bin=$(swift build "${flags[@]}" --show-bin-path)
app="$work/Floppy.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Scripts/Info.plist "$app/Contents/"
cat > "$work/main.swift" <<'SWIFT'
import Core
import Foundation
let limits = PlacementControl()
let reviewed = CommandLine.arguments.last == "reviewed"
try check(limits.stage("Unknown") == .browse &&
          limits.stage("OneDrive") == (reviewed ? .copy : .browse) &&
          limits.stage("Dropbox") == (reviewed ? .move : .browse), "Invalid embedded policy")
var local = limits
local.limits["OneDrive"] = .move
try check(local.stage("OneDrive") == (reviewed ? .copy : .browse), "Raised the signed limit")
local.halted = true
try check(local.stage("Dropbox") == .browse, "Safety pause lost")
SWIFT
binary="$app/Contents/MacOS/Floppy"
xcrun swiftc -j 2 -swift-version 5 -I "$bin" "$bin/Core.o" "$work/main.swift" -o "$binary"
resource="$app/Contents/Resources/PlacementStages.json"
"$binary" missing
printf '%s' '{"OneDrive":"unknown stage","Dropbox":"Reviewed move"}' > "$resource"
"$binary" malformed
printf '%s' '{"OneDrive":"Verified copy","Dropbox":"Reviewed move"}' > "$resource"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
"$binary" reviewed
printf '%s' '{}' > "$resource"
if codesign --verify --strict "$app" 2>/dev/null; then
    echo 'Policy tampering went undetected' >&2
    exit 1
fi
echo 'PASS distribution compile flag, missing and malformed policy, sealed limits, unknown providers, local override and tamper rejection'
