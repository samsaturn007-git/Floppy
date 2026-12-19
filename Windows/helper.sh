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
patch -s "$src/lib/oauthutil/oauthutil.go" < Scripts/cloud-pkce.patch
patch -s "$src/backend/onedrive/onedrive.go" < Scripts/cloud-onedrive.patch
patch -s -d "$src" -p1 < Scripts/cloud-vfs.patch
cp Scripts/cloud-live.go "$src/vfs/floppy.go"
cp Scripts/cloud-revisions.go "$src/backend/drive/floppy.go"
sed -e 's|"syscall"|"golang.org/x/sys/windows"|' -e 's/|syscall.O_NOFOLLOW//' \
 -e 's/syscall.Flock(.*$/windows.LockFileEx(windows.Handle(lock.Fd()), windows.LOCKFILE_EXCLUSIVE_LOCK\|windows.LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, \&windows.Overlapped{})/' \
 -e 's/syscall.EWOULDBLOCK/windows.ERROR_LOCK_VIOLATION/' Scripts/cloud-writeback.go > "$src/vfs/vfscache/floppy.go"
sed -e 's|cmd/nfsmount|cmd/cmount|' Scripts/cloud-main.go > "$tmp/main.go"
cp Windows/drive.go "$tmp/direct.go"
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
 go build -mod=readonly -trimpath -o "$out/test-drive" "$tmp/main.go" "$tmp/direct.go"
 exit
fi
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -tags cmount -mod=readonly -trimpath \
 -ldflags="-s -w -X github.com/rclone/rclone/fs.Version=v1.76.1-floppy" \
 -o "$out/floppy-drive.exe" "$tmp/main.go" "$tmp/direct.go"
