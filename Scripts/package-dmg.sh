#!/bin/bash
# Package the tested universal Mac app and verify the copy on the disk image.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=$(cd "${FLOPPY_DIST:-$PWD/dist}" && pwd -P)
app="$destination/Floppy.app"
codesign --verify --deep --strict "$app"
cmp Scripts/Info.plist "$app/Contents/Info.plist"
for tool in Floppy rclone floppy-agent; do
    for arch in arm64 x86_64; do
        xcrun lipo "$app/Contents/MacOS/$tool" -verify_arch "$arch"
    done
done
(cd "$destination" && shasum -a 256 -c SHA256SUMS)
version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
name="Floppy-$version.dmg"
work=$(mktemp -d)
trap 'if [[ -d "$work/mounted/Floppy.app" ]]; then hdiutil detach "$work/mounted" || exit 1; fi; rm -rf "$work"' EXIT
mkdir "$work/source" "$work/mounted"
ditto "$app" "$work/source/Floppy.app"
ln -s /Applications "$work/source/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Floppy $version" \
    -srcfolder "$work/source" "$work/$name"
hdiutil verify -quiet "$work/$name"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/mounted" "$work/$name"
codesign --verify --deep --strict "$work/mounted/Floppy.app"
diff -qr "$app" "$work/mounted/Floppy.app"
[[ "$(readlink "$work/mounted/Applications")" == /Applications ]]
hdiutil detach -quiet "$work/mounted"
mv "$work/$name" "$destination/"
(cd "$destination" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
