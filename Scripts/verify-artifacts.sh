#!/bin/bash
# Offline check of this checkout's three release archives. No public network calls.
{
    set -euo pipefail
    cd "$(dirname "$0")/.."
    destination=$(cd "${FLOPPY_DIST:-$PWD/dist}" && pwd -P)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    (
        cd "$destination"
        # Recompute the full expected manifests so omitted entries also fail.
        shasum -a 256 Floppy-{Mac,Source,Recovery}.zip | diff -u Archives.sha256 -
        shasum -a 256 Floppy.app/Contents/MacOS/Floppy floppy-recover floppy-agent Floppy-Recovery.html |
            diff -u SHA256SUMS -
        echo "PASS all expected archives and standalone files match their SHA-256 manifests"
        for archive in Floppy-{Mac,Source,Recovery}.zip; do
            unzip -tq "$archive"
        done
    )
    ditto -x -k "$destination/Floppy-Mac.zip" "$tmp/mac"
    ditto -x -k "$destination/Floppy-Source.zip" "$tmp/source"
    ditto -x -k "$destination/Floppy-Recovery.zip" "$tmp/recovery"
    codesign --verify --deep --strict "$destination/Floppy.app"
    codesign --verify --deep --strict "$tmp/mac/Floppy.app"
    diff -qr "$destination/Floppy.app" "$tmp/mac/Floppy.app"
    cmp Scripts/Info.plist "$tmp/mac/Floppy.app/Contents/Info.plist"
    # build.sh signs only the embedded agent after copying it from SwiftPM.
    # Apply the same step to a scratch copy before comparing the binaries.
    cp "$destination/floppy-agent" "$tmp/floppy-agent"
    codesign --force --sign - "$tmp/floppy-agent"
    cmp "$tmp/floppy-agent" "$tmp/mac/Floppy.app/Contents/MacOS/floppy-agent"
    cmp Companion/Floppy-Recovery.html "$tmp/mac/Floppy.app/Contents/Resources/Floppy-Recovery.html"
    cmp "$destination/floppy-recover" "$tmp/recovery/floppy-recover"
    cmp "$destination/Floppy-Recovery.html" "$tmp/recovery/Floppy-Recovery.html"
    cmp Companion/Floppy-Recovery.html "$tmp/recovery/Floppy-Recovery.html"
    echo "PASS signed app bundle and recovery archive match release files"

    for item in Package.swift .gitignore README.md; do cmp "$item" "$tmp/source/$item"; done
    for item in Sources Scripts Docs Samples Companion .github; do
        diff -qr -x .DS_Store "$item" "$tmp/source/$item"
    done
    for script in Scripts/*.sh Scripts/*.py; do
        [[ -x "$tmp/source/$script" ]] || { echo "Missing execute permission on $script" >&2; exit 1; }
    done
    echo "PASS source archive matches checkout"
    fixture="$tmp/source/Samples/RestoreDrill"
    reader="$tmp/recovery/floppy-recover"
    "$reader" "$fixture/Vault" "$fixture/Sample.floppykit" --verify
    "$reader" "$fixture/Vault" "$fixture/Sample.floppykit" "$tmp/output"
    printf 'Floppy restore drill v1\n' | cmp - "$tmp/output/Recovered/Check.txt"
    echo "PASS packaged recovery utility restored the source archive sample byte for byte"
    exit 0
}
