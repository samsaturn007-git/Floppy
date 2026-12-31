#!/bin/bash
# Keep the app, tests, toolchain and any children in the background.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M8_LOW_PRIORITY:-} != 1 ]]; then
    export FLOPPY_M8_LOW_PRIORITY=1
    exec /usr/bin/nice -n 19 /usr/sbin/taskpolicy -b -c utility /bin/bash "$PWD/Scripts/test-m8.sh" "$@"
fi
export FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2 FLOPPY_GOOGLE_DESKTOP_CLIENT=''
mkdir -p .build
work=$(mktemp -d "$PWD/.build/m8-checks.XXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ $# == 1 && $1 == --suite ]]; then
    export FLOPPY_DIST
    FLOPPY_DIST=$(mktemp -d "$PWD/.build/m8-suite.XXXXXX")
    export FLOPPY_LAYOUT_OUTPUT="$FLOPPY_DIST/Previews"
    mkdir "$FLOPPY_LAYOUT_OUTPUT"
    echo "Keeping isolated package and renders in $FLOPPY_DIST"
    Scripts/build.sh debug
    unzip -q "$FLOPPY_DIST/Floppy.app/Contents/Resources/Floppy-Tabs.zip" -d "$work/tabs"
    diff -r Companion/Floppy-Tabs "$work/tabs"
elif [[ $# != 0 ]]; then
    echo 'usage: Scripts/test-m8.sh [--suite]' >&2
    exit 2
else
    swift build -j 2 --target Core
fi
bin=$(swift build --show-bin-path)
xcrun swiftc -j 2 -D M8_CHECKS -parse-as-library -swift-version 5 -I "$bin" "$bin/Core.o" \
    Sources/Floppy/{ClipHistory,DesktopSession,DesktopOverlay,PrivateReview}.swift Scripts/M8Checks.swift -o "$work/check"
"$work/check"
# Exercise the same partner policy with a harmless probe and a sibling fixture.
sed -n '/^    (version 1)/,/^    (allow file-read-data file-write/p' Sources/Floppy/PrivateReview.swift > "$work/profile"
mkdir "$work/stage" "$work/db"
printf 'Fixture' > "$work/sibling"
cat > "$work/restrictions.c" <<'C'
#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netinet/in.h>
static int refused(void) { return errno == EPERM || errno == EACCES; }
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    if (open(argv[1], O_RDONLY) >= 0 || !refused()) return 2;
    if (open(argv[1], O_WRONLY) >= 0 || !refused()) return 3;
    if (open(argv[2], O_CREAT | O_EXCL | O_WRONLY, 0600) < 0) return 4;
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = {.sin_len = sizeof(addr), .sin_family = AF_INET,
      .sin_port = htons(1), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    if (sock >= 0 && connect(sock, (void *)&addr, sizeof(addr)) == 0) return 5;
    if (!refused()) return 6;
    if (fork() >= 0 || !refused()) return 7;
    return 0;
}
C
xcrun clang "$work/restrictions.c" -o "$work/restrictions"
sandbox-exec -D "TOOL=$work/restrictions" -D "STAGE=$work/stage" -D "CELLAR=$work/db" \
    -D "CERTS=$work/db" -D "DB=$work/db" -f "$work/profile" "$work/restrictions" "$work/sibling" "$work/stage/private"
echo "PASS partner sandbox denies sibling read, outside write, network and fork while allowing private scratch"
node Scripts/test-tabs.cjs
if [[ ${1:-} == --suite ]]; then
    if [[ ${FLOPPY_M8_BROWSER:-0} == 1 ]]; then node Scripts/test-tabs.cjs --browser "$work/tabs"; fi
    Scripts/test.sh --app
    Scripts/test-layout.sh --m8-suite
    Scripts/test-similarity.sh
    Scripts/test-m6.sh
    "$FLOPPY_DIST/Floppy.app/Contents/MacOS/Floppy" --check-cloud-search
    codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
    (cd "$FLOPPY_DIST" && shasum -a 256 -c SHA256SUMS)
fi
