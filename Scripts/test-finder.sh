#!/bin/bash
# Local Finder gate. Use fixtures only, never an installed app or a user account.
set -euo pipefail
cd "$(dirname "$0")/.."
export FLOPPY_DIST="${FLOPPY_DIST:-$PWD/dist/Mac-M4-Development}"
export FLOPPY_M2_FIXTURE=1 FLOPPY_REUSE_CHECKS=1 NSUnbufferedIO=YES
export GOMAXPROCS="${GOMAXPROCS:-2}" FLOPPY_BUILD_JOBS="${FLOPPY_BUILD_JOBS:-2}"
if [[ ${1:-} != --worker ]]; then
    # Darwin background timer coalescing distorts the paced media fixtures.
    exec /usr/bin/nice -n 18 /bin/bash Scripts/test-finder.sh --worker "$@"
fi
shift
case "${1:-}" in
    --build) Scripts/build.sh release; shift ;;
esac
[[ $# == 0 ]] || { echo 'Usage: Scripts/test-finder.sh [--build]' >&2; exit 2; }
app="$FLOPPY_DIST/Floppy.app"
codesign --verify --deep --strict "$app"
(cd "$FLOPPY_DIST" && shasum -a 256 -c SHA256SUMS)
Scripts/test-finder-probe.sh
GOFLAGS=-race Scripts/cloud-helper.sh --test-browse
GOFLAGS=-race Scripts/cloud-helper.sh --test-saves
Scripts/cloud-helper.sh --test-game
Scripts/cloud-helper.sh --test-reload
Scripts/test-cloud-drive.sh --packaged --finder-routes
Scripts/test-cloud-drive.sh --packaged --conflicts
Scripts/volume-test.sh --cloud
Scripts/test-finder-reserve.sh
python3 -u Scripts/test-provider-retry.py "$app/Contents/MacOS/rclone"
python3 -u Scripts/test-oauth-rotation.py
python3 -u Scripts/test-upload-bridge.py
python3 -u Scripts/test-google-drive.py
python3 -u Scripts/live-local.py --drive --packaged
python3 -u Scripts/live-local.py --drive --packaged --repair
Scripts/test-m2-field.sh build
python3 -u Scripts/live-local.py --field --folder --rounds 1
python3 -u Scripts/live-local.py --field --rounds 1
python3 -u Scripts/live-local.py --field --extra-field
python3 -u Scripts/live-local.py --field --retry-field --throttle
python3 -u Scripts/live-local.py --field --retry-field
FLOPPY_MEDIA_CACHE=1 python3 -u Scripts/test-finder-media.py
FLOPPY_MEDIA_CACHE=0 python3 -u Scripts/test-finder-media.py
python3 -u Scripts/live-studio.py --playback
Scripts/test-finder-player.sh --preview
Scripts/test-layout.sh --drive-recovery 20
Scripts/test-layout.sh
echo 'PASS local Finder subset. See Docs/Mac-M4.md for independent field gates.'
