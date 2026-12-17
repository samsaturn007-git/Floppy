#!/bin/bash
# Explicit opt-in. This downloads about 3.9 GB from public Google Cloud Storage.
# Keep the whole run, including exit, in one compound command. Bash parses it
# before starting work and never rereads a changed file after the long transfer.
{
    set -euo pipefail
    cd "$(dirname "$0")/.."
    destination=$(cd "${FLOPPY_DIST:-$PWD/dist}" && pwd -P)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    binary=Floppy.app/Contents/MacOS/Floppy
    expected=$(plutil -extract CFBundleShortVersionString raw -o - Scripts/Info.plist)
    build=$(plutil -extract CFBundleVersion raw -o - Scripts/Info.plist)
    (
        cd "$destination"
        shasum -a 256 -c Archives.sha256
        shasum -a 256 -c SHA256SUMS
        shasum -a 256 Floppy-Mac.zip "$binary" >"$tmp/identity"
        cat "$tmp/identity"
    )
    ditto -x -k "$destination/Floppy-Mac.zip" "$tmp"
    plist="$tmp/Floppy.app/Contents/Info.plist"
    if [[ $(plutil -extract CFBundleShortVersionString raw -o - "$plist") != "$expected" ||
          $(plutil -extract CFBundleVersion raw -o - "$plist") != "$build" ]]; then
        echo "Expected Floppy $expected build $build. Check FLOPPY_DIST." >&2
        exit 1
    fi
    verify_application() {
        codesign --verify --deep --strict "$tmp/Floppy.app"
        codesign --verify --deep --strict "$destination/Floppy.app"
        cmp "$tmp/$binary" "$destination/$binary"
        (cd "$destination" && shasum -a 256 -c "$tmp/identity")
    }
    verify_application
    echo "PASS extracted application signature and executable comparison"
    "$tmp/$binary" --public-multi-gib | tee "$tmp/result"
    grep -Fxq "Public read using Floppy $expected (release). Anonymous HTTPS only." "$tmp/result"
    grep -Fxq 'Simulated process loss at 33554432' "$tmp/result"
    grep -Fxq 'Starting at 33554432 / 3896346349 bytes' "$tmp/result"
    grep -Eq '^PASS Google public HTTPS download 3896346349 bytes, process exit and HTTP 206 restart at 33554432, .* SHA-256 d3985ea5e9077ed524c131d6884953fd06efff2da7ba5b0012a2eba41486d313[.] ' "$tmp/result"
    verify_application
    echo "PASS release application unchanged after public read"
    exit 0
}
