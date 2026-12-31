#!/bin/bash
# Exercise the Finder write reserve without consuming the Mac's free space.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${FLOPPY_DIST:-$PWD/dist}/Floppy.app"
codesign --verify --deep --strict "$app"
tmp=$(mktemp -d /private/tmp/FloppyReserve.XXXXXXXX)
export FLOPPY_STATUS_DIR="$tmp/status" FLOPPY_EXPORT=/Floppy
export FLOPPY_ACCOUNT_IDS='{"Test":"17894043-F507-43B9-AC0A-15ECB960098A"}'
export FLOPPY_REMOTES=""
mkdir "$tmp"/{status,cache,source,drive}
function cleanup_reserve() {
    local mounts
    mounts=$(/sbin/mount) || return 1
    if [[ "$mounts" == *" on $tmp/drive ("* ]]; then
        /sbin/umount "$tmp/drive" || return 1
    fi
    if [[ -n "${helper:-}" ]]; then
        kill -TERM "$helper" 2>/dev/null || true
        wait "$helper" || true
    fi
    if [[ -e "$tmp/attached" ]]; then hdiutil detach "$tmp/cache" || return 1; fi
    rm -rf "$tmp"
}
trap cleanup_reserve EXIT
hdiutil create -size 160m -fs APFS -volname FloppyReserve -type SPARSE "$tmp/fixture" >/dev/null
hdiutil attach -nobrowse -mountpoint "$tmp/cache" "$tmp/fixture.sparseimage" >/dev/null
touch "$tmp/attached"
printf '[floppy]\ntype = combine\nupstreams = Test=%s/source\n' "$tmp" >"$tmp/fixture.conf"
printf 'keep me' >"$tmp/source/existing.txt"
"$app/Contents/MacOS/rclone" --config "$tmp/fixture.conf" nfsmount floppy: "$tmp/drive" \
    --addr "$tmp/drive.sock" --nfs-mount-path /Floppy --vfs-cache-mode full --cache-dir "$tmp/cache" \
    --vfs-write-back 1s --vfs-cache-poll-interval 10s --vfs-cache-min-free-space 1Gi \
    -o nobrowse,noexec,nosuid,nodev,locallocks,soft,timeo=50,retrans=4,actimeo=1,nonegnamecache \
    >"$tmp/helper.log" 2>&1 &
helper=$!
python3 - "$tmp" <<'PY'
import os, errno, time, sys
from pathlib import Path
root = Path(sys.argv[1])
file = root/'drive/Test/existing.txt'
for _ in range(100):
    if file.exists():
        break
    time.sleep(0.1)
assert file.exists() and os.path.ismount(root/'drive')
assert os.statvfs(root/'cache').f_blocks * os.statvfs(root/'cache').f_frsize < 1 << 30
try:
    with file.open('wb', buffering=0) as f:
        f.write(b'replace')
        os.fsync(f.fileno())
except OSError as e:
    print('Mounted overwrite refused with errno', e.errno)
    assert e.errno in (errno.ENOSPC, errno.EIO)
else:
    raise RuntimeError('A write was admitted below the reserve')
try:
    with (file.parent/'new.txt').open('xb', buffering=0) as f:
        f.write(b'pending')
        os.fsync(f.fileno())
except OSError as e:
    # go-nfs maps a failed fs.Create to NFSStatusAccess. Verify the
    # actual ENOSPC cause in the isolated helper log as well.
    print('Mounted create refused with errno', e.errno)
    assert e.errno in (errno.ENOSPC, errno.EIO, errno.EACCES)
    if e.errno == errno.EACCES:
        assert 'no space left on device' in (root/'helper.log').read_text().lower()
else:
    raise RuntimeError('A new file was admitted below the reserve')
time.sleep(3)
assert not (root/'source/new.txt').exists(), 'A refused save created an online file'
assert (root/'source/existing.txt').read_bytes() == b'keep me'
assert not list((root/'source').glob('*conflict*'))
print('PASS 160 MiB APFS cache refused creation and replacement and preserved the existing file')
PY
