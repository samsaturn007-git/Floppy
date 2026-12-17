#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Checks
bin=$(swift build -c release --show-bin-path)
tmp=$(mktemp -d)
mount="$tmp/mount"
function remove_test_disk() {
  if [[ -f "$tmp/attached" ]]; then hdiutil detach "$mount" || return 1; fi
  rm -rf "$tmp"
}
trap remove_test_disk EXIT
hdiutil create -size 160m -fs APFS -volname FloppyFixture -type SPARSE "$tmp/fixture" >/dev/null
hdiutil attach -nobrowse -mountpoint "$mount" "$tmp/fixture.sparseimage" >/dev/null
touch "$tmp/attached"
FLOPPY_TEST_IMAGE="$tmp/fixture.sparseimage" "$bin/Checks" --disk "$mount"
