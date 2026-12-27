#!/bin/bash
# Build a small, source-pinned rclone with desktop OAuth for public clients.
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$PWD/.build/cloud"
if [[ -n "${GOARCH:-}" ]]; then dir="$dir/${GOARCH}"; fi
mkdir -p "$dir"
tmp=$(mktemp -d "$dir/build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
command -v go >/dev/null || { echo "Floppy Cloud Drive requires Go 1.26 or later to build." >&2; exit 1; }
export GOWORK=off MACOSX_DEPLOYMENT_TARGET=26.2
export CGO_CFLAGS="-mmacosx-version-min=26.2" CGO_LDFLAGS="-mmacosx-version-min=26.2"
module=github.com/rclone/rclone@v1.76.1
go mod download -json "$module" > "$tmp/module.json"
archive=$(python3 - "$tmp/module.json" <<'PYTHON'
import json, sys
with open(sys.argv[1]) as f:
    module = json.load(f)
if module["Sum"] != "h1:YreBBzOylSemPwtocvA9+Y1L3W6NbUrLoqqYk4MH2GY=":
    sys.exit("Unexpected rclone source checksum")
print(module["Zip"])
PYTHON
)
# Patch an isolated copy. Never edit the user's Go module cache.
echo "5eeb57d5e6a6c6628bb7b428f055ec5af816f6211d0c22556124628e9e4ec5fd  $archive" | shasum -a 256 -c - >&2
unzip -oq "$archive" -d "$tmp" -x "*/testdata/*"
src="$tmp/$module"
patch -s "$src/lib/oauthutil/oauthutil.go" < Scripts/cloud-pkce.patch
patch -s "$src/backend/onedrive/onedrive.go" < Scripts/cloud-onedrive.patch
patch -s -d "$src" -p1 < Scripts/cloud-vfs.patch
patch -s -d "$src" -p1 < Scripts/cloud-socket.patch
cp Scripts/cloud-warm.go "$src/vfs/floppy_warm.go"
cp Scripts/cloud-live.go "$src/vfs/floppy.go"
cp Scripts/cloud-pages.go "$src/cmd/serve/nfs/floppy_pages.go"
cp Scripts/cloud-game.go "$src/vfs/floppy_game.go"
cp Scripts/cloud-writeback.go "$src/vfs/vfscache/floppy.go"
cp Scripts/cloud-revisions.go "$src/backend/drive/floppy.go"
if [[ ${1:-} == --test-browse ]]; then
    # Only the isolated helper sources and Floppy tests are needed. The
    # upstream integration suites import every optional storage backend.
    rm -f "$src/vfs/"*_test.go "$src/cmd/serve/nfs/"*_test.go
    cp Scripts/cloud-browse_test.go "$src/vfs/floppy_browse_test.go"
    cp Scripts/cloud-pages_test.go "$src/cmd/serve/nfs/floppy_pages_test.go"
    (cd "$src" && go test -mod=readonly -run '^TestFloppy(Browse|Quota|Pages)' ./vfs ./cmd/serve/nfs)
    exit
fi
if [[ ${1:-} == --test-game ]]; then
    cp Scripts/cloud-game_test.go "$src/vfs/floppy_game_test.go"
    (cd "$src" && go test -mod=readonly -run '^TestFloppyGame' ./vfs)
    exit
fi
# A separate, disposable binary for the loopback Drive API test only.
# No endpoint override is compiled into the distributed helper.
if [[ ${1:-} == --google-fixture ]]; then
    [[ "$2" =~ ^[0-9]{1,5}$ ]] || exit 2
    dir=$(mktemp -d "$dir/fixture.XXXXXX")
    sed -i '' "s|drive.NewService(context.Background(), option.WithHTTPClient(f.client))|drive.NewService(context.Background(), option.WithHTTPClient(f.client), option.WithEndpoint(\"http://127.0.0.1:$2/drive/v3/\"))|g" "$src/backend/drive/drive.go"
    grep -q 'option.WithEndpoint("http://127.0.0.1:' "$src/backend/drive/drive.go"
fi
main="$PWD/Scripts/cloud-main.go"
cd "$src"
go build -mod=readonly -trimpath \
    -ldflags="-s -w -X github.com/rclone/rclone/fs.Version=v1.76.1-floppy" \
    -o "$tmp/rclone" "$main"
mv -f "$tmp/rclone" "$dir/rclone"
echo "$dir/rclone"
