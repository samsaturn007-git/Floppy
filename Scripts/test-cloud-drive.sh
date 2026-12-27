#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d "$PWD/.build/drive.XXXXXX")
fixture=""
function clean_drive_checks() {
    rm -rf "$work"
    if [[ -n "$fixture" ]]; then
        rm -f "$fixture"
        rmdir "$(dirname "$fixture")"
    fi
}
trap clean_drive_checks EXIT
if [[ ${1:-} == --google-fixture ]]; then
    helper=$(Scripts/cloud-helper.sh --google-fixture "$2")
    fixture="$helper"
elif [[ ${1:-} == --packaged ]]; then
    app="${FLOPPY_DIST:-$PWD/dist}/Floppy.app"
    codesign --verify --deep --strict "$app"
    helper="$app/Contents/MacOS/rclone"
    if [[ ${2:-} == --intel ]]; then
        # Exercise the shipped x86_64 slice even when Swift's host process is arm64.
        # The original app and its signature remain untouched.
        /usr/bin/arch -x86_64 "$app/Contents/MacOS/Floppy" --check-cloud-search
        xcrun lipo "$helper" -thin x86_64 -output "$work/rclone-intel"
        helper="$work/rclone-intel"
        codesign --verify --strict "$helper"
    else
        "$app/Contents/MacOS/Floppy" --check-cloud-search
    fi
    # Keep live tests opt-in and pass the actual bundled helper to the read-only test.
    if [[ ${2:-} == --google-browse || ${2:-} == --google-rapid ]]; then
        shift
    fi
else
    helper=$(Scripts/cloud-helper.sh)
fi
# A non-private address must fail before reaching mount_nfs.
mkdir "$work"/{source,mount,shared}
chmod 755 "$work/shared"
for address in '127.0.0.1:0' "$work/shared/test.sock"; do
    if "$helper" --config "$work/empty.conf" nfsmount "$work/source" "$work/mount" \
        --addr "$address" --vfs-cache-mode full --cache-dir "$work/cache" --retries 1 \
        >"$work/refused.log" 2>&1 || ! grep -q 'Floppy requires a private socket directory' "$work/refused.log"; then
        echo "Expected refusal of non-private mount address" >&2
        exit 1
    fi
done
echo "PASS rejected TCP and shared socket directories"
swift build --target Core
bin=$(swift build --show-bin-path)
app="$work/CloudChecks.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Only the local redirect is inspected. No requests go to the provider.
echo '{"installed":{"client_id":"floppy-checks.apps.googleusercontent.com","client_secret":"fixture"}}' > "$app/Contents/Resources/GoogleDesktop.json"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CloudChecks</string>
<key>CFBundleIdentifier</key><string>local.floppy.cloudchecks.$(uuidgen)</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" \
    Sources/Floppy/Cloud{Disk,Search,Video,Workspace}.swift Sources/Floppy/DriveWorkspace.swift Scripts/{CloudChecks,FieldChecks,WorkspaceChecks}.swift -o "$app/Contents/MacOS/CloudChecks"
codesign --force --sign - "$app"
"$app/Contents/MacOS/CloudChecks" "$helper" "$@"
