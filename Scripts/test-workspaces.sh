#!/bin/bash
# Cross-volume tests use a throwaway APFS image, never the user's drives.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p .build
temp=$(mktemp -d "$PWD/.build/workspace-volume.XXXXXX")
volume="$temp/mount"
mkdir "$volume"
function clean_workspace_volume() {
  local mounts
  mounts=$(/sbin/mount) || return 1
  if [[ -n "${attached:-}" && "$mounts" == *" on $volume ("* ]]; then
    hdiutil detach "$volume" || return 1
  fi
  rm -rf "$temp"
}
trap clean_workspace_volume EXIT
hdiutil create -quiet -type SPARSE -size 2g -fs APFS -volname FloppyFixture "$temp/disk"
attached=1
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$temp/disk.sparseimage"
export FLOPPY_WORKSPACE_TEST_VOLUME="$volume"
if [[ -n "${FLOPPY_DIST:-}" ]]; then
  Scripts/test-cloud-drive.sh --packaged --workspaces
else
  Scripts/test-cloud-drive.sh --workspaces
fi
