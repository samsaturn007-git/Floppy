#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build ../dist/Windows
version=$(node -p 'require("electron/package.json").version')
archive="electron-v$version-win32-x64.zip"
if [[ ! -f "build/$archive" ]]; then
 curl --fail --location --retry 3 --output "build/$archive.part" "https://github.com/electron/electron/releases/download/v$version/$archive"
 mv "build/$archive.part" "build/$archive"
fi
node -e 'const fs=require("fs"),name=process.argv[1];if(require("crypto").hash("sha256",fs.readFileSync("build/"+name))!==require("./node_modules/electron/checksums.json")[name])throw Error("Electron checksum mismatch")' "$archive"
if [[ -n ${FLOPPY_EXPLORER_MSIX:-} ]]; then
  export FLOPPY_REQUIRE_SIGNATURE=1
  osslsigncode verify -in "$FLOPPY_EXPLORER_MSIX"
fi
node assets.mjs
bash helper.sh
bash native/cross.sh
python3 explorer.py
npm test
bundle=build/Floppy
rm -rf "$bundle"
unzip -oq "build/$archive" -d "$bundle"
rm "$bundle/resources/default_app.asar"
mkdir -p "$bundle/resources/app"
cp -R app package.json "$bundle/resources/app/"
cp build/{floppy-recover.exe,floppy-drive.exe,floppy-cloud.exe,rclone-license.txt} "$bundle/"
cp build/floppy-recover.exe "$bundle/floppy-agent.exe"
cp README.md "$bundle/Read Me.txt"
node brand.mjs
bash sign.sh "$bundle/"*.exe
file "$bundle/"*.exe
export COPYFILE_DISABLE=1
rm -f build/Floppy.zip
(cd build && zip -q -X -r -6 Floppy.zip Floppy)
unzip -tq build/Floppy.zip
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w -H=windowsgui" -o build/Floppy-Setup.exe setup.go
node brand.mjs setup
bash sign.sh build/Floppy-Setup.exe
cp build/Floppy.zip ../dist/Windows/Floppy-Windows-x64.zip
cp build/Floppy-Setup.exe ../dist/Windows/Floppy-Setup-x64.exe
cp README.md "../dist/Windows/Read Me.txt"
python3 source.py
cd ../dist/Windows
shasum -a 256 Floppy-Windows-x64.zip Floppy-Setup-x64.exe Floppy-Windows-Source.zip > SHA256SUMS
shasum -a 256 -c SHA256SUMS
cd ../../Windows
python3 verify.py
node ../Scripts/sign-update.mjs windows ../dist/Windows --if-configured
