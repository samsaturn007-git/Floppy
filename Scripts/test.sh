#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for flag in "$@"; do
    if [[ "$flag" == --app && ! -d "${FLOPPY_DIST:-$PWD/dist}/Floppy.app" ]]; then
        # Keep a missing package distinct from an invalid signature. Never replace
        # an existing application or use an installed copy as a test fixture.
        if [[ -n "${FLOPPY_DIST:-}" ]]; then
            echo "Missing Floppy.app under FLOPPY_DIST. Run Scripts/build.sh first." >&2
            exit 1
        fi
        mkdir -p .build
        fixture=$(mktemp -d "$PWD/.build/archive-check.XXXXXX")
        trap 'rm -rf "$fixture"' EXIT
        export FLOPPY_DIST="$fixture"
        Scripts/build.sh
    fi
done
swift build -j 3
bin=$(swift build --show-bin-path)
"$bin/Checks" --cli "$@"
if [[ -f "$bin/Core.o" ]]; then
    xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Sources/Floppy/{Model,DiskUsage,SpaceMonitor,CacheSchedule,ScanOptions,Design,WorkspaceDesign,Scenery,CanvasArtwork,ActionArtwork,Naming,Organization,FinderOrganize,Discovery,Applications,Maintenance,ProjectCleanup,ReviewedTrash,ApplicationTools,SettingsBackup,Browsing,GlassTabs,SearchAndTime,Schedules,Desktop,Media,Network,CloudForm,SharePanel}.swift Scripts/FlowCheck.swift -o .build/FlowCheck
    .build/FlowCheck
fi
