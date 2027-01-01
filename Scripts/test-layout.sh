#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -j "${FLOPPY_BUILD_JOBS:-3}" --product Floppy
bin=$(swift build --show-bin-path)
work=$(mktemp -d "$PWD/.build/layout.XXXXXX")
trap 'rm -rf "$work"' EXIT
fixture="$work/LayoutChecks.app/Contents"
mkdir -p "$fixture"/{MacOS,Resources}
cp Sources/Floppy/Resources/*.jpg Sources/Floppy/Resources/{FloppyBird.png,FloppySmall.png,UpdateKey.txt,GoogleLight.png,GoogleDark.png,Microsoft.svg} Companion/Floppy-Recovery.html "$fixture/Resources/"
# Keep the link inputs stable during the standalone UI compilation.
cp "$bin"/{Core,ReleaseRead}.o "$work/"
xcrun swiftc -j "${FLOPPY_BUILD_JOBS:-3}" -swift-version 5 -package-name floppy -module-name Floppy -D LAYOUT_CHECKS \
    -parse-as-library -I "$bin" "$work/Core.o" "$work/ReleaseRead.o" \
    Sources/Floppy/*.swift Scripts/{DriveRecoveryChecks,LayoutChecks,M5Checks,RoomChecks,SampleAccess}.swift -o "$fixture/MacOS/LayoutChecks"
if [[ ${1:-} == --m9-suite || ${1:-} == --pilot-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --pilot-accessibility
    if [[ $1 == --pilot-accessibility ]]; then exit 0; fi
    codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
    "$fixture/MacOS/LayoutChecks" --drive-recovery "$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone"
    # Reuse the compiled harness, with a new private state directory, mount
    # and preferences domain for every short process-recovery drill.
    repeats=${FLOPPY_M9_RECOVERY_REPEATS:-0}
    [[ "$repeats" =~ ^(0|[1-9][0-9]?|100)$ ]] || exit 2
    for ((i=1; i<=repeats; i++)); do
        echo "Isolated Finder recovery $i of $repeats"
        FLOPPY_M9_EDIT_SECONDS=0 "$fixture/MacOS/LayoutChecks" --drive-recovery "$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone"
    done
    set -- --m8-suite
fi
if [[ ${1:-} == --m8-suite || ${1:-} == --utilities-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --utilities-accessibility
    if [[ $1 == --utilities-accessibility ]]; then exit 0; fi
    set -- --m7-suite
fi
if [[ ${1:-} == --m7-suite || ${1:-} == --system-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --system-accessibility
    if [[ $1 == --system-accessibility ]]; then exit 0; fi
    set -- --m6-suite
fi
if [[ ${1:-} == --m6-suite || ${1:-} == --m6-accessibility ]]; then
    if [[ -n ${FLOPPY_DIST:-} ]]; then
        codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
        cp "$FLOPPY_DIST/Floppy.app/Contents/MacOS/floppy-studio" "$fixture/MacOS/"
    else
        swift build -j "${FLOPPY_BUILD_JOBS:-2}" --product floppy-studio
        cp "$bin/floppy-studio" "$fixture/MacOS/"
    fi
    xcrun swiftc -j 2 -swift-version 5 -I "$bin" "$work/Core.o" Scripts/M6Access.swift -o "$work/ExportAccess"
    "$work/ExportAccess" "$fixture/MacOS/LayoutChecks"
    if [[ $1 == --m6-accessibility ]]; then exit 0; fi
    set -- --m5-suite
fi
if [[ ${1:-} == --m5 || ${1:-} == --m5-suite ]]; then
    swift build -j "${FLOPPY_BUILD_JOBS:-3}" --product floppy-agent
    agent="$bin/floppy-agent"
    if [[ -n ${FLOPPY_DIST:-} ]]; then
        codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
        agent="$FLOPPY_DIST/Floppy.app/Contents/MacOS/floppy-agent"
    fi
    "$fixture/MacOS/LayoutChecks" --m5 "$agent"
    if [[ $1 == --m5-suite ]]; then
        "$fixture/MacOS/LayoutChecks" --tools-accessibility
        "$fixture/MacOS/LayoutChecks" --sample-accessibility
        "$fixture/MacOS/LayoutChecks"
    fi
elif [[ ${1:-} == --drive-recovery ]]; then
    if [[ -n ${FLOPPY_DIST:-} ]]; then
        codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
        helper="$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone"
    else
        helper=$(Scripts/cloud-helper.sh)
    fi
    rounds=${2:-1}
    [[ "$rounds" =~ ^([1-9][0-9]?|100)$ ]] || exit 2
    for ((i=1; i<=rounds; i++)); do
        "$fixture/MacOS/LayoutChecks" --drive-recovery "$helper"
    done
elif [[ ${1:-} == --guide-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --guide-accessibility
elif [[ ${1:-} == --tools-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --tools-accessibility
elif [[ ${1:-} == --sample-accessibility ]]; then
    "$fixture/MacOS/LayoutChecks" --sample-accessibility
else
    if [[ ${1:-} == --all ]]; then
        helper="${FLOPPY_DIST:-$PWD/dist}/Floppy.app/Contents/MacOS/rclone"
        test -x "$helper"
        rounds=${FLOPPY_RECOVERY_ROUNDS:-1}
        [[ "$rounds" =~ ^([1-9][0-9]?|100)$ ]] || exit 2
        for ((i=1; i<=rounds; i++)); do
            "$fixture/MacOS/LayoutChecks" --drive-recovery "$helper"
        done
    fi
    if [[ ${1:-} == --with-accessibility || ${1:-} == --all ]]; then
        "$fixture/MacOS/LayoutChecks" --sample-accessibility
        "$fixture/MacOS/LayoutChecks" --guide-accessibility
    fi
    "$fixture/MacOS/LayoutChecks"
fi
