#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --worker ]]; then
    exec /usr/bin/nice -n 18 /bin/bash Scripts/test-finder-player.sh --worker "$@"
fi
shift
if [[ $# != 0 && ( $# != 1 || $1 != --preview && $1 != --finder ) ]]; then
    echo "Usage: Scripts/test-finder-player.sh [--preview|--finder]" >&2
    exit 2
fi
app="${FLOPPY_DIST:-$PWD/dist/Mac-M4-Development}/Floppy.app"
codesign --verify --deep --strict "$app"
root=$(mktemp -d /private/tmp/Floppy-Player.XXXXXXXX)
mkdir "$root/Source" "$root/Drive"

helper="$app/Contents/MacOS/rclone"
function finish_player() {
    local mounts
    for n in {1..30}; do
        mounts=$(/sbin/mount) || return 1
        if [[ "$mounts" != *"on $root/Drive "* ]]; then break; fi
        sleep 1
        if /sbin/umount "$root/Drive"; then break; fi
    done
    mounts=$(/sbin/mount) || return 1
    if [[ "$mounts" == *"on $root/Drive "* ]]; then
        echo "Could not eject isolated volume $root/Drive" >&2
        return 1
    fi
    if [[ -n "${job:-}" ]]; then
        kill -TERM "$job" 2>/dev/null || true
        wait "$job" || true
    fi
    rm -rf "$root"
    if [[ -n "${job:-}" ]]; then echo 'PASS released the read-only test volume'; fi
}
trap finish_player EXIT
if [[ $# == 0 ]]; then swiftc Scripts/FinderPlayer.swift -o "$root/player"; fi
if [[ ${1:-} == --finder ]]; then
    swiftc Scripts/FinderWindow.swift -o "$root/window"
    view="Floppy-View-$(uuidgen)"
    mkdir "$root/Source/$view"
    for n in 1 2 3 4; do echo "$n" >"$root/Source/$view/FloppySample$n.txt"; done
    ready="$root/Drive/$view/FloppySample4.txt"
else
    ready="$root/Drive/Floppy-Scrub-Fixture.mp4"
    ffmpeg -loglevel error -f lavfi -i 'testsrc2=size=640x360:rate=24:duration=16' -an -c:v libx264 -threads 2 \
    -preset ultrafast -g 24 -movflags faststart "$root/Source/Floppy-Scrub-Fixture.mp4"
fi
FLOPPY_EXPORT=/Floppy "$helper" nfsmount "$root/Source" "$root/Drive" --addr "$root/drive.sock" --config "$root/private.conf" --vfs-cache-mode writes --cache-dir "$root/cache" --read-only -o ro,nobrowse,noexec,nosuid,nodev,locallocks,soft,timeo=50,retrans=4,noappledouble,noapplexattr,actimeo=1,nonegnamecache,rsize=1048576 --nfs-mount-path /Floppy >"$root/log" 2>&1 &
job=$!
for n in {1..50}; do if [[ -f "$ready" ]]; then break; fi; sleep .2; done
if [[ ! -f "$ready" ]]; then cat "$root/log"; exit 1; fi

if [[ $# == 0 ]]; then
    "$root/player" "$root/Drive/Floppy-Scrub-Fixture.mp4"
elif [[ $1 == --finder ]]; then
    "$root/window" "$root/Drive/$view"
else
    # Keep thumbnail generation offscreen. Only generated files ever enter
    # Quick Look. Never flush the desktop's system thumbnail cache.
    python3 - "$root" <<'PY'
import hashlib, os, shutil, struct, subprocess, sys, time
from pathlib import Path

root = Path(sys.argv[1])
movie = root/'Drive'/'Floppy-Scrub-Fixture.mp4'
preview = root/'Preview'
preview.mkdir()
start = time.monotonic()
subprocess.run(['/usr/bin/qlmanage', '-t', '-s', '512', '-o', preview, movie],
               timeout=45, check=True, stdout=subprocess.DEVNULL)
elapsed = time.monotonic() - start
png, = preview.glob('*.png')
header = png.read_bytes()[:24]
width, height = struct.unpack('>II', header[16:])
if header[:8] != b'\x89PNG\r\n\x1a\n' or min(width, height) < 100:
    raise RuntimeError('No usable Quick Look thumbnail')
print(f'PASS Quick Look {width}x{height} thumbnail in {elapsed:.3f} s')
start = time.monotonic()
frame = subprocess.check_output(['ffmpeg', '-loglevel', 'error', '-threads', '2', '-ss', '12',
    '-i', movie, '-frames:v', '1', '-c:v', 'rawvideo', '-threads', '1', '-pix_fmt', 'rgb24',
    '-f', 'rawvideo', '-'], timeout=45)
if len(frame) != 640 * 360 * 3:
    raise RuntimeError('Missing frame at 12 seconds')
print(f'PASS FFmpeg opened, sought and decoded one frame in {time.monotonic() - start:.3f} s')
expected = hashlib.sha256((root/'Source'/movie.name).read_bytes()).digest()
copy = root/'Restored.mp4'
start = time.monotonic()
with movie.open('rb') as source, copy.open('xb') as destination:
    shutil.copyfileobj(source, destination)
    destination.flush()
    os.fsync(destination.fileno())
if hashlib.sha256(copy.read_bytes()).digest() != expected:
    raise RuntimeError('Restored file differs from source')
print(f'PASS restored and verified {copy.stat().st_size} bytes in {time.monotonic() - start:.3f} s')
PY
fi
