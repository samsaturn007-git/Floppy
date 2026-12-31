#!/bin/bash
# The field runner is separate from the normal CloudChecks temporary test profile.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
profile="$PWD/.build/m2-field"
if [[ ${FLOPPY_M2_FIXTURE:-0} == 1 ]]; then profile="$PWD/.build/m2-fixture"; fi
app="$profile/M2Field.app"
if [[ ${1:-} == build ]]; then
    source="${FLOPPY_DIST:-$PWD/dist/Mac-Development}/Floppy.app"
    codesign --verify --strict --deep "$source"
    swift build -j "${FLOPPY_BUILD_JOBS:-3}" --target Core
    bin=$(swift build --show-bin-path)
    mkdir -p "$profile"
    build=$(mktemp -d "$profile/build.XXXXXX")
    trap 'rm -rf "$build"' EXIT
    next="$build/M2Field.app"
    mkdir -p "$next/Contents/"{MacOS,Resources}
    cp "$source/Contents/MacOS/rclone" "$next/Contents/MacOS/"
    client=${FLOPPY_GOOGLE_DESKTOP_CLIENT:-"$source/Contents/Resources/GoogleDesktop.json"}
    if [[ -f "$client" ]]; then
        python3 - "$client" "$next/Contents/Resources/GoogleDesktop.json" <<'PY'
import json, sys
from pathlib import Path
record = json.loads(Path(sys.argv[1]).read_text())["installed"]
selected = {key:record[key] for key in ("client_id","client_secret")}
if not selected["client_id"].endswith(".apps.googleusercontent.com") or not selected["client_secret"]:
    raise SystemExit("Missing desktop client")
Path(sys.argv[2]).write_text(json.dumps(dict(installed=selected)))
PY
        echo "Google registration included for this isolated runner"
    fi
    cat > "$next/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>M2Field</string>
<key>CFBundleIdentifier</key><string>local.floppy.m2field</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
    xcrun swiftc -j "${FLOPPY_BUILD_JOBS:-3}" -D M2_FIELD -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" \
        Sources/Floppy/Cloud{Disk,Finder,Search,Video,Workspace}.swift Sources/Floppy/DriveWorkspace.swift \
        Scripts/M2Field.swift -o "$next/Contents/MacOS/M2Field"
    codesign --force --sign - "$next"
    codesign --verify --strict --deep "$next"
    cmp "$source/Contents/MacOS/rclone" "$next/Contents/MacOS/rclone"
    if [[ -e "$app" ]]; then mv "$app" "$build/previous.app"; fi
    mv "$next" "$app"
    echo "PASS signed test runner with identical packaged helper"
    exit
fi
if [[ ! -x "$app/Contents/MacOS/M2Field" ]]; then
    echo "Build the isolated runner first with Scripts/test-m2-field.sh build" >&2
    exit 2
fi
codesign --verify --strict --deep "$app"
exec "$app/Contents/MacOS/M2Field" "$@"
