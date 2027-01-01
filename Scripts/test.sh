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
swift build -j "${FLOPPY_BUILD_JOBS:-3}"
bin=$(swift build --show-bin-path)
if [[ ${1:-} != --m7 ]]; then "$bin/Checks" --cli "$@"; fi
if [[ -f "$bin/Core.o" ]]; then
    xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Sources/Floppy/{Model,ScanHistory,ScanSnapshots,DiskUsage,LiveStatus,SpaceMonitor,CacheRules,AppCare,SystemInventory,SystemTools,SystemReport,SystemCommands,CacheSchedule,ScanOptions,Design,WorkspaceDesign,FolderScanView,Scenery,CanvasArtwork,ActionArtwork,Naming,Organization,FinderOrganize,Discovery,Applications,Maintenance,ProjectCleanup,ReviewedTrash,ApplicationTools,SettingsBackup,Browsing,GlassTabs,SearchAndTime,Schedules,Desktop,GlobalFind,Media,Network,CloudForm,SharePanel}.swift Scripts/{FlowCheck,M7Checks}.swift -o .build/FlowCheck
    .build/FlowCheck "$@"
else
    echo "Missing Core.o. The model checks could not be linked." >&2
    exit 1
fi
