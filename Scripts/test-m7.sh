#!/bin/bash
# All changes are made to disposable fixture files. Never upgrade a real
# package, remove a Docker object or change a macOS permission here.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M7_LOW_PRIORITY:-} != 1 ]]; then
    export FLOPPY_M7_LOW_PRIORITY=1
    exec /usr/bin/nice -n 19 /usr/sbin/taskpolicy -c utility /bin/bash "$PWD/Scripts/test-m7.sh" "$@"
fi
export FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2 FLOPPY_GOOGLE_DESKTOP_CLIENT=''
if [[ $# == 0 ]]; then
    Scripts/test.sh --m7
    exit 0
fi
if [[ $# != 1 || $1 != --suite ]]; then
    echo "usage: Scripts/test-m7.sh [--suite]" >&2
    exit 2
fi
mkdir -p .build
export FLOPPY_DIST
FLOPPY_DIST=$(mktemp -d "$PWD/.build/m7-review.XXXXXX")
export FLOPPY_LAYOUT_OUTPUT="$FLOPPY_DIST/Previews"
mkdir "$FLOPPY_LAYOUT_OUTPUT"
echo "Keeping development package and fixture renders in $FLOPPY_DIST"
Scripts/build.sh debug
Scripts/test.sh --app
Scripts/test-layout.sh --m7-suite
Scripts/test-similarity.sh
Scripts/test-m6.sh
"$FLOPPY_DIST/Floppy.app/Contents/MacOS/Floppy" --check-cloud-search
codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
(cd "$FLOPPY_DIST" && shasum -a 256 -c SHA256SUMS)
