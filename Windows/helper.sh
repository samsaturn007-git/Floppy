#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Windows/build
tmp=$(mktemp -d "$PWD/Windows/build/go.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export GOWORK=off
module=github.com/rclone/rclone@v1.76.1
archive=$(go mod download -json "$module" | python3 -c 'import json,sys;print(json.load(sys.stdin)["Zip"])')
echo "5eeb57d5e6a6c6628bb7b428f055ec5af816f6211d0c22556124628e9e4ec5fd  $archive" | shasum -a 256 -c -
unzip -oq "$archive" -d "$tmp" -x "*/testdata/*"
src="$tmp/$module"
patch -s "$src/lib/oauthutil/oauthutil.go" < Scripts/cloud-callback.patch
patch -s "$src/lib/oauthutil/oauthutil.go" < Scripts/cloud-pkce.patch
patch -s "$src/backend/onedrive/onedrive.go" < Scripts/cloud-onedrive.patch
patch -s -d "$src" -p1 < Scripts/cloud-vfs.patch
cp Scripts/cloud-warm.go "$src/vfs/floppy_warm.go"
cp Scripts/cloud-game.go "$src/vfs/floppy_game.go"
cp Scripts/cloud-live.go "$src/vfs/floppy.go"
cp Scripts/cloud-revisions.go "$src/backend/drive/floppy.go"
patch -s -d "$src" -p1 < Scripts/cloud-finder.patch
cp Scripts/cloud-finder.go "$src/backend/combine/floppy.go"
cp Scripts/cloud-ranges.go "$src/fs/fshttp/floppy_ranges.go"
cp Scripts/cloud-http.go "$src/fs/fshttp/floppy.go"
cp Scripts/cloud-writeback.go "$src/vfs/vfscache/floppy.go"
patch -s -d "$src" -p1 < Scripts/Archive/dropbox.patch
mkdir -p "$src/lib/floppyarchive" "$src/cmd/floppyarchive"
cp Scripts/Archive/*.go "$src/lib/floppyarchive/"
cp Scripts/Archive/command/*.go "$src/cmd/floppyarchive/"
cp Scripts/Archive/bridge/rest/client.go "$src/lib/rest/floppy.go"
for backend in drive dropbox box webdav onedrive; do
  cp "Scripts/Archive/bridge/$backend/client.go" "$src/backend/$backend/floppy_archive.go"
done
if [[ "${1:-}" == --test-local ]]; then
 # Skip upstream network integration suites in the isolated module.
 rm -f "$src/vfs/"*_test.go "$src/lib/oauthutil/"*_test.go
 for backend in drime pcloud; do
   rm -f "$src/backend/$backend/"*_test.go
   cp "Windows/tests/helper/${backend}_test.go" "$src/backend/$backend/floppy_provider_test.go"
 done
 cp Scripts/cloud-auth_test.go "$src/lib/oauthutil/floppy_auth_test.go"
 cp Scripts/cloud-http_test.go "$src/fs/fshttp/floppy_test.go"
 cp Windows/tests/helper/listing_test.go "$src/vfs/floppy_scale_test.go"
 cp Windows/tests/helper/seeks_test.go "$src/fs/fshttp/floppy_seek_test.go"
 cp Scripts/cloud-browse_test.go "$src/vfs/floppy_browse_test.go"
else
 python3 Windows/helper_windows.py "$src"
fi
sed -e 's|cmd/nfsmount|cmd/cmount|' Scripts/cloud-main.go > "$tmp/main.go"
cp Windows/drive.go "$tmp/direct.go"
cp Windows/native/config_*.go "$src/fs/config/configfile/"
python3 Windows/config_scope.py "$src"
python3 Windows/provider_setup.py "$src"
cp Windows/pages.go "$tmp/pages.go"
for backend in drive box dropbox onedrive; do
  cp "Windows/native/owner-$backend.go" "$src/backend/$backend/floppy_owner.go"
done
# Request a clean WinFsp unmount over the private stdin pipe.
python3 - "$src/cmd/cmount/mount.go" <<'PYTHON'
import sys,pathlib
file=pathlib.Path(sys.argv[1])
s=file.read_text()
needle='return errChan, unmount, mountpoint, nil'
assert s.count(needle)==1
file.write_text(s.replace(needle, """if os.Getenv("FLOPPY_STATUS_DIR") != "" {
 go func(){
  var command [1]byte
  if n, _ := os.Stdin.Read(command[:]); n == 1 && command[0] == 'E' { _ = unmount() }
 }()
}
""" + needle))
PYTHON
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o Windows/build/floppy-recover.exe Windows/launcher.go
out="$PWD/Windows/build"
cp "$src/COPYING" "$out/rclone-license.txt"
cd "$src"
if [ "${1-}" = "--test-local" ]; then
 sed -i '' '/cmd\/cmount/d' "$tmp/main.go"
 go test -mod=readonly -count=1 ./lib/floppyarchive
 go test -mod=readonly -v -count=1 -run "^TestWindows" ./vfs ./fs/fshttp ./backend/drime ./backend/pcloud
 go test -mod=readonly -count=100 -run '^TestFloppy(Callback|Save)' ./lib/oauthutil ./fs/fshttp
 go test -mod=readonly -count=1 -run '^TestFloppy(Browse|Quota)' ./vfs
 go build -mod=readonly -trimpath -o "$out/test-drive" "$tmp/main.go" "$tmp/direct.go" "$tmp/pages.go"
 exit
fi
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -tags cmount -mod=readonly -trimpath \
 -ldflags="-s -w -X github.com/rclone/rclone/fs.Version=v1.76.1-floppy" \
 -o "$out/floppy-drive.exe" "$tmp/main.go" "$tmp/direct.go" "$tmp/pages.go"
