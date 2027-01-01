#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d "$PWD/.build/drive.XXXXXX")
fixture=""
googleClient=""
function clean_drive_checks() {
    rm -rf "$work"
    if [[ -n "$fixture" ]]; then
        rm -f "$fixture"
        rmdir "$(dirname "$fixture")"
    fi
}
trap clean_drive_checks EXIT
if [[ "${1:-}" == --auth-fixture ]]; then
    helper=$(Scripts/cloud-helper.sh --auth-fixture "$2")
    fixture="$helper"
elif [[ "${1:-}" == --google-fixture ]]; then
    helper=$(Scripts/cloud-helper.sh --google-fixture "$2")
    fixture="$helper"
elif [[ ${1:-} == --packaged ]]; then
    app="${FLOPPY_DIST:-$PWD/dist}/Floppy.app"
    codesign --verify --deep --strict "$app"
    helper="$app/Contents/MacOS/rclone"
    if [[ ${2:-} == --google-sign-in ]]; then
        googleClient="$app/Contents/Resources/GoogleDesktop.json"
        [[ -f "$googleClient" ]] || { echo 'Google Drive requires a configured Floppy.app' >&2; exit 1; }
        set -- --auth-only --google-sign-in
    fi
    if [[ ${2:-} == --intel ]]; then
        # Exercise the shipped x86_64 slice even when Swift's host process is arm64.
        # The original app and its signature remain untouched.
        /usr/bin/arch -x86_64 "$app/Contents/MacOS/Floppy" --check-cloud-search
        xcrun lipo "$helper" -thin x86_64 -output "$work/rclone-intel"
        helper="$work/rclone-intel"
        codesign --verify --strict "$helper"
    elif [[ ${2:-} != --google-sign-in ]]; then
        # Auth-only checks use loopback and do not require Spotlight indexing.
        "$app/Contents/MacOS/Floppy" --check-cloud-search
    fi
    # Keep live tests opt-in and pass the actual bundled helper to the read-only test.
    if [[ ${2:-} == --google-browse || ${2:-} == --google-rapid ]]; then
        shift
    fi
else
    if [[ ${1:-} == --google-sign-in ]]; then
        echo 'Use --packaged --google-sign-in to test a configured build.' >&2
        exit 2
    fi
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
swift build -j 2 --target Core
bin=$(swift build --show-bin-path)
app="$work/CloudChecks.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Only the local redirect is inspected. No requests go to the provider.
if [[ -n "$googleClient" ]]; then
    install -m 600 "$googleClient" "$app/Contents/Resources/GoogleDesktop.json"
else
    echo '{"installed":{"client_id":"floppy-checks.apps.googleusercontent.com","client_secret":"fixture"}}' > "$app/Contents/Resources/GoogleDesktop.json"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CloudChecks</string>
<key>CFBundleIdentifier</key><string>local.floppy.cloudchecks.$(uuidgen)</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
# Keep compiler time out of timed loopback server scenarios. Cache only the
# test executable. Each invocation gets its own signed bundle and test ID.
sources=(Sources/Floppy/Cloud{Disk,Finder,Search,Video,Workspace}.swift Sources/Floppy/DriveWorkspace.swift
         Scripts/{CloudChecks,FinderChecks,ArchiveChecks,FieldChecks,WorkspaceChecks}.swift)
executable="$app/Contents/MacOS/CloudChecks"
cache=""
if [[ ${FLOPPY_REUSE_CHECKS:-0} == 1 ]]; then
    key=$({ swiftc -version; shasum -a 256 "$bin/Core.o" "${sources[@]}" Scripts/test-cloud-drive.sh; } | shasum -a 256 | cut -d' ' -f1)
    cache="$PWD/.build/CloudChecks-$key"
fi
if [[ -n "$cache" && -x "$cache" && ! -L "$cache" ]]; then
    cp "$cache" "$executable"
else
    xcrun swiftc -j "${FLOPPY_BUILD_JOBS:-2}" -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" "${sources[@]}" -o "$executable"
    if [[ -n "$cache" ]]; then
        cp "$executable" "$work/CachedChecks"
        mv "$work/CachedChecks" "$cache"
    fi
fi
codesign --force --sign - "$app"
"$app/Contents/MacOS/CloudChecks" "$helper" "$@"
