#!/bin/bash
# Verify the universal Mac app, then package it and check the disk image.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=$(cd "${FLOPPY_DIST:-$PWD/dist}" && pwd -P)
app="$destination/Floppy.app"
codesign --verify --deep --strict --all-architectures "$app"
cmp Scripts/Info.plist "$app/Contents/Info.plist"
for executable in "$app/Contents/MacOS/"{Floppy,rclone,floppy-agent,floppy-studio} "$destination/"{floppy-agent,floppy-recover}; do
    for architecture in arm64 x86_64; do
        xcrun lipo "$executable" -verify_arch "$architecture"
    done
    codesign --verify --strict --all-architectures "$executable"
done
cmp "$destination/floppy-agent" "$app/Contents/MacOS/floppy-agent"
/usr/bin/unzip -p "$app/Contents/Resources/Floppy-Desktop.zip" floppy-agent |
    cmp - "$app/Contents/MacOS/floppy-agent"
/usr/bin/unzip -p "$app/Contents/Resources/Floppy.mcpb" server/floppy-agent |
    cmp - "$app/Contents/MacOS/floppy-agent"
(cd "$destination" && shasum -a 256 -c SHA256SUMS)
version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
name="Floppy-$version.dmg"
work=$(mktemp -d)
cleanup() {
    if [[ -d "$work/mounted/Floppy.app" ]]; then
        hdiutil detach "$work/mounted" || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
python3 -m venv "$work/tools"
python="$work/tools/bin/python"
"$python" -m pip install --disable-pip-version-check --quiet --only-binary=:all: --require-hashes -r Scripts/installer-requirements.txt
mkdir -p "$work/source/.background" "$work/mounted"
swift Scripts/InstallerArt.swift "$work/source/.background/Install.tiff"
ditto "$app" "$work/source/Floppy.app"
ln -s /Applications "$work/source/Applications"
cp "$app/Contents/Resources/Floppy.icns" "$work/source/.VolumeIcon.icns"
# Write aliases on the actual volume so their file IDs survive compression.
hdiutil create -quiet -fs HFS+ -format UDRW -volname "Floppy $version" \
    -srcfolder "$work/source" "$work/edit.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/mounted" "$work/edit.dmg"
SetFile -a C "$work/mounted"
"$python" Scripts/installer-layout.py "$work/mounted" write
hdiutil detach -quiet "$work/mounted"
hdiutil convert -quiet "$work/edit.dmg" -format UDZO -o "$work/$name"
if [[ -n ${FLOPPY_DEVELOPER_ID:-} ]]; then
    [[ "$FLOPPY_DEVELOPER_ID" == "Developer ID Application: "* ]] || exit 1
    codesign --force --sign "$FLOPPY_DEVELOPER_ID" --timestamp --identifier local.floppy.mac.dmg "$work/$name"
    codesign --verify --strict "$work/$name"
fi
hdiutil verify -quiet "$work/$name"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/mounted" "$work/$name"
codesign --verify --deep --strict --all-architectures "$work/mounted/Floppy.app"
"$python" Scripts/installer-layout.py "$work/mounted" verify
diff -qr "$app" "$work/mounted/Floppy.app"
[[ "$(readlink "$work/mounted/Applications")" == /Applications ]]
hdiutil detach -quiet "$work/mounted"
mv "$work/$name" "$destination/"
(cd "$destination" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
