#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
swift build -j "${FLOPPY_BUILD_JOBS:-2}" --product floppy-studio
bin=$(swift build --show-bin-path)
worker="$bin/floppy-studio"
if [[ -n "${FLOPPY_DIST:-}" ]]; then
    codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
    worker="$FLOPPY_DIST/Floppy.app/Contents/MacOS/floppy-studio"
fi
test -x "$worker"
root=$(mktemp -d /private/tmp/Floppy-M6.XXXXXX)
mount="$root/Small"
cleanup() {
    local mounts
    mounts=$(/sbin/mount) || return 1
    if [[ "$mounts" == *" on $mount ("* ]]; then
        hdiutil detach "$mount" -quiet || { echo "Could not detach $mount" >&2; return 1; }
    fi
    rm -rf "$root"
}
trap cleanup EXIT
xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Scripts/M6Checks.swift -o "$root/check"
mkdir -p "$root/word" "$root/ppt/slides" "$root/xl/worksheets" "$mount"
printf '%s' '<w:document xmlns:w="urn:word"><w:p><w:t>Office text</w:t></w:p></w:document>' > "$root/word/document.xml"
printf '%s' '<p:sld xmlns:p="urn:slide" xmlns:a="urn:item"><a:p><a:t>Slide text</a:t></a:p></p:sld>' > "$root/ppt/slides/slide1.xml"
printf '%s' '<sst><si><t>Cell text</t></si></sst>' > "$root/xl/sharedStrings.xml"
printf '%s' '<worksheet><row><c t="s"><v>0</v></c></row></worksheet>' > "$root/xl/worksheets/sheet1.xml"
(
    cd "$root"
    /usr/bin/zip -q input.docx word/document.xml
    /usr/bin/zip -q input.pptx ppt/slides/slide1.xml
    /usr/bin/zip -q input.xlsx xl/sharedStrings.xml xl/worksheets/sheet1.xml
    touch word/vbaProject.bin
    /usr/bin/zip -q macro.docx word/document.xml word/vbaProject.bin
)
ffmpeg -nostdin -v error -filter_threads 1 -f lavfi -i 'testsrc2=size=320x180:rate=30:duration=3' \
    -f lavfi -i 'sine=frequency=330:duration=3:sample_rate=48000' -c:v libx264 -threads 2 -c:a aac "$root/sample.mp4"
ffmpeg -nostdin -v error -filter_threads 1 -f lavfi -i 'color=blue:size=320x180:rate=30:duration=3' \
    -f lavfi -i 'sine=frequency=660:duration=3:sample_rate=48000' -c:v libx264 -threads 2 -c:a aac "$root/blue.mov"

# Check the actual worker rules in a separate process. Neither test changes host networking.
sed -n '/^ *(version 1)/,/^ *(allow file-read-data file-write\*/p' Sources/Core/Studio.swift > "$root/policy"
test -s "$root/policy"
cat > "$root/deny.c" <<'C'
#include <sys/socket.h>
#include <netinet/in.h>
#include <errno.h>
#include <stdio.h>
int main(void) {
    int fd = socket(AF_INET,SOCK_STREAM,0);
    struct sockaddr_in a = { .sin_len=sizeof(a), .sin_family=AF_INET, .sin_port=htons(1),
                             .sin_addr.s_addr=htonl(INADDR_LOOPBACK) };
    if (fd>=0 && connect(fd,(void *)&a,sizeof(a))==0) return 1;
    if (errno!=EPERM && errno!=EACCES) return 1;
    printf("denied");
}
C
clang "$root/deny.c" -o "$root/deny"
sandbox-exec -D "WORKER=$root/deny" -D "BIN=$root" -D "BUNDLE=$root" -D "STAGE=$root" -f "$root/policy" "$root/deny" > "$root/sandbox-proof"
# A bounded image, never the startup volume. Refuse to fill a mount with unexpected identity or capacity.
hdiutil create -quiet -size 48m -fs HFS+ -volname FloppyM6Small "$root/Small.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$root/Small.dmg"
python3 - "$mount" <<'PY'
import errno,os,sys
p=sys.argv[1]
v=os.statvfs(p)
if not os.path.ismount(p) or os.stat(p).st_dev==os.stat(os.path.dirname(p)).st_dev or v.f_blocks*v.f_frsize>50*1024*1024:
    raise SystemExit("Refuse writes outside 48 MiB fixture")
try:
    with open(p+"/filler","xb",buffering=0) as f:
        for _ in range(64):
            f.write(b"."*1048576)
        os.fsync(f.fileno())
except OSError as e:
    if e.errno!=errno.ENOSPC: raise
    print("PASS ENOSPC observed on isolated 48 MiB image")
else:
    raise SystemExit("Expected ENOSPC")
PY
"$root/check" "$worker" "$root" "$mount"
# Seek either side of the join. The first source is blue at 660 Hz, the second a test pattern at 330 Hz.
python3 - "$root/Joined.mp4" <<'PY'
import array, subprocess, sys
for t, expected in [(1.30,660),(1.70,330)]:
    cmd=["ffmpeg","-v","error","-threads","2","-filter_threads","1","-ss",str(t),"-i",sys.argv[1]]
    rgb=subprocess.check_output(cmd+["-an","-frames:v","1","-vf","scale=1:1","-pix_fmt","rgb24","-threads","1","-f","rawvideo","pipe:1"])
    wave=array.array("h",subprocess.check_output(cmd+["-vn","-t","0.1","-ar","48000","-ac","1","-f","s16le","pipe:1"]))
    frequency=10*sum(a<0<=b for a,b in zip(wave,wave[1:]))
    if len(rgb)!=3 or (rgb[2]>220 and rgb[0]<20)!=(expected==660) or abs(frequency-expected)>30:
        raise SystemExit(f"Bad join or sync at {t}, {list(rgb)}, {frequency} Hz")
    print(f"PASS seek {t:.2f} s · expected video and {frequency} Hz audio")
PY
if [[ "${FLOPPY_M6_OPEN:-0}" == 1 ]]; then
    xcrun swiftc Scripts/M6Open.swift -o "$root/open"
    "$root/open" "$root"
fi
