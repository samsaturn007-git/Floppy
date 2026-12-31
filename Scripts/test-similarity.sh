#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# ffmpeg generates disposable test images, test patterns and tones only.
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to generate the media fixtures." >&2; exit 1; }
swift build -j "${FLOPPY_BUILD_JOBS:-3}" --target Core
bin=$(swift build --show-bin-path)
work=$(mktemp -d "$PWD/.build/similarity.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" \
    Sources/Floppy/Similarity.swift Scripts/SimilarityChecks.swift -o "$work/Compare"
function fixture() { ffmpeg -nostdin -loglevel error "$@"; }
fixture -i Sources/Floppy/Resources/Aurora.jpg -vf scale=640:-1 "$work/one.jpg"
fixture -i "$work/one.jpg" -vf scale=320:-1 "$work/two.png"
fixture -f lavfi -i color=red:size=640x360 -frames:v 1 "$work/other.png"
fixture -f lavfi -i testsrc2=size=320x180:rate=12:duration=2 -c:v h264 "$work/one.mp4"
fixture -i "$work/one.mp4" -vf scale=256:144 "$work/two.mov"
fixture -f lavfi -i color=blue:size=320x180:duration=2 "$work/other.mp4"
fixture -f lavfi -i sine=frequency=330:duration=2 "$work/one.wav"
fixture -i "$work/one.wav" -af volume=0.35 "$work/two.aiff"
fixture -f lavfi -i sine=frequency=660:duration=2 "$work/other.wav"
"$work/Compare" "$work"
