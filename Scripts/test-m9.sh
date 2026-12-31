#!/bin/bash
# Uses pinned build dependencies and synthetic loopback services. No live accounts or submission.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M9_LOW_PRIORITY:-} != 1 ]]; then
    export FLOPPY_M9_LOW_PRIORITY=1
    # The paced localhost server models RTT with short sleeps. Darwin's
    # background timer coalescing distorts these measurements.
    if [[ ${1:-} == --audit ]]; then
        exec /usr/bin/nice -n 19 /bin/bash "$PWD/Scripts/test-m9.sh" "$@"
    fi
    exec /usr/bin/nice -n 19 /usr/sbin/taskpolicy -b -c utility /bin/bash "$PWD/Scripts/test-m9.sh" "$@"
fi
export FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2 FLOPPY_GOOGLE_DESKTOP_CLIENT='' PYTHONDONTWRITEBYTECODE=1
export FLOPPY_M2_FIXTURE=1 FLOPPY_M8_LOW_PRIORITY=1 FLOPPY_REUSE_CHECKS=1
unset FLOPPY_DAV_ROOT FLOPPY_DRIVE_CA FLOPPY_DAV FLOPPY_TEST_ID FLOPPY_TEST_PASSWORD FLOPPY_STUDIO_DISK
unset FLOPPY_WORKSPACE_TEST_REPO FLOPPY_WORKSPACE_TEST_VOLUME
unset FLOPPY_DEVELOPER_ID FLOPPY_NOTARY_PROFILE FLOPPY_STAGES FLOPPY_M6_OPEN FLOPPY_CHECK_FAVORITE
case "${1:---focused}:$#" in
    --focused:0|--focused:1)
        Scripts/test-m9-release.py
        Scripts/test-placement.sh --m9
        exit ;;
    --suite:1|--audit:1)
        mkdir -p dist
        export FLOPPY_DIST
        FLOPPY_DIST=$(mktemp -d "$PWD/dist/Mac-M9-local.XXXXXX")
        echo "Keeping private development build and logs at $FLOPPY_DIST"
        FLOPPY_HARDENED=1 FLOPPY_UNIVERSAL=1 Scripts/build.sh release
        ;;
    *) echo "usage: Scripts/test-m9.sh [--focused | --suite | --audit]" >&2; exit 2 ;;
esac
qa="$FLOPPY_DIST/QA"
export FLOPPY_M9_EDIT_SECONDS="${FLOPPY_M9_EDIT_SECONDS:-180}"
if [[ $1 == --audit ]]; then export FLOPPY_M9_RECOVERY_REPEATS=20; fi
export FLOPPY_LAYOUT_OUTPUT="$FLOPPY_DIST/Previews"
mkdir "$qa" "$FLOPPY_LAYOUT_OUTPUT"
function run_m9_check() {
    local label=$1
    shift
    echo "Checking $label"
    "$@" 2>&1 | tee "$qa/$label.log"
}
run_m9_check signatures Scripts/m9-audit.py
run_m9_check gates Scripts/test-m9-release.py
run_m9_check notary-fixture Scripts/test-m9-notary.py
run_m9_check stages Scripts/test-m9-stages.sh
run_m9_check wrapper python3 Scripts/test-release-wrapper.py
run_m9_check pilot Scripts/test-placement.sh --m9 --stress
run_m9_check rollback Scripts/test-m9-rollback.sh
run_m9_check r1 Scripts/test-scan-baseline.sh --r1
run_m9_check packaged Scripts/test.sh --app --large
run_m9_check spotlight "$FLOPPY_DIST/Floppy.app/Contents/MacOS/Floppy" --check-cloud-search
if [[ $(uname -m) == arm64 ]] && /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then
    run_m9_check intel-search /usr/bin/arch -x86_64 "$FLOPPY_DIST/Floppy.app/Contents/MacOS/Floppy" --check-cloud-search
    run_m9_check intel-routes Scripts/test-cloud-drive.sh --packaged --intel --finder-routes
    run_m9_check intel-restore /usr/bin/arch -x86_64 "$FLOPPY_DIST/floppy-recover" Samples/RestoreDrill/Vault Samples/RestoreDrill/Sample.floppykit --verify
fi
if [[ ${FLOPPY_M9_HOSTS:-0} == 1 ]]; then
    run_m9_check plugins python3 Scripts/test-mcp-hosts.py
fi
run_m9_check box-service node BoxService/test.mjs
run_m9_check guide-sync Scripts/export-guides.sh --check
run_m9_check guide-service node GuideService/test.mjs
run_m9_check privacy Scripts/test-m8.sh
if [[ ${FLOPPY_M8_BROWSER:-0} == 1 ]]; then
    tabs=$(mktemp -d)
    trap 'rm -rf "$tabs"' EXIT
    unzip -q "$FLOPPY_DIST/Floppy.app/Contents/Resources/Floppy-Tabs.zip" -d "$tabs"
    run_m9_check tabs node Scripts/test-tabs.cjs --browser "$tabs"
    run_m9_check demo node Scripts/test-demo.cjs
fi
run_m9_check layout Scripts/test-layout.sh --m9-suite
if [[ $1 == --audit ]]; then
    run_m9_check recovery-timing python3 Scripts/check-finder-recovery.py "$qa/layout.log"
fi
run_m9_check media Scripts/test-m6.sh
run_m9_check similarity Scripts/test-similarity.sh
run_m9_check pressure Scripts/volume-test.sh --cloud
run_m9_check reserve Scripts/test-finder-reserve.sh
run_m9_check drive Scripts/test-cloud-drive.sh --packaged
run_m9_check routes Scripts/test-cloud-drive.sh --packaged --finder-routes
run_m9_check conflicts Scripts/test-cloud-drive.sh --packaged --conflicts
run_m9_check field Scripts/test-m2-field.sh build
run_m9_check guards python3 Scripts/test-m2-field-guards.py
run_m9_check callbacks Scripts/cloud-helper.sh --test-auth
run_m9_check oauth-rotation python3 Scripts/test-oauth-rotation.py
run_m9_check upload-bridge python3 Scripts/test-upload-bridge.py
run_m9_check google-drive python3 Scripts/test-google-drive.py
run_m9_check retry python3 Scripts/test-provider-retry.py "$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone"
if [[ $1 == --audit ]]; then
    # All profile data and mounted paths here belong to the test harness.
    # Never run the external provider, interactive Finder or power drills.
    run_m9_check web-reader "$(swift build --show-bin-path)/Checks" --cli --web
    run_m9_check finder-probe Scripts/test-finder-probe.sh
    run_m9_check archive-protocol env GO111MODULE=off go test -count=100 ./Scripts/Archive
    run_m9_check archive-race env GO111MODULE=off go test -race ./Scripts/Archive
    for check in browse saves reload game; do
        run_m9_check "helper-$check" env GOFLAGS=-race Scripts/cloud-helper.sh "--test-$check"
    done
    run_m9_check workspaces Scripts/test-workspaces.sh
    run_m9_check loopback-storage python3 -u Scripts/live-local.py
    run_m9_check folder python3 -u Scripts/live-local.py --field --folder --rounds 1
    run_m9_check dav python3 -u Scripts/live-local.py --field --rounds 1
    run_m9_check competing python3 -u Scripts/live-local.py --field --extra-field
    run_m9_check throttled python3 -u Scripts/live-local.py --field --retry-field --throttle
    run_m9_check interrupted python3 -u Scripts/live-local.py --field --retry-field
    run_m9_check dav-drive python3 -u Scripts/live-local.py --drive --packaged
    run_m9_check repair python3 -u Scripts/live-local.py --drive --packaged --repair
    run_m9_check asset-stream python3 -u Scripts/live-local.py --drive --packaged --stream --cached
    run_m9_check asset-direct python3 -u Scripts/live-local.py --drive --packaged --stream
    run_m9_check quicklook Scripts/test-finder-player.sh --preview
    run_m9_check cached env FLOPPY_MEDIA_CACHE=1 python3 -u Scripts/test-finder-media.py
    run_m9_check streamed env FLOPPY_MEDIA_CACHE=0 python3 -u Scripts/test-finder-media.py
    run_m9_check playback python3 -u Scripts/live-studio.py --playback
fi
run_m9_check packaging Scripts/package.sh
run_m9_check archives Scripts/verify-artifacts.sh
run_m9_check image Scripts/package-dmg.sh
Scripts/m9-release.py template > "$qa/review-template.json"
for phase in pilot broad; do
    report="$qa/review-$phase.log"
    if Scripts/m9-release.py "$phase" "$qa/review-template.json" > "$report"; then
        echo "Unexpected $phase approval" >&2
        exit 1
    else
        [[ $? -eq 1 ]] && grep -qx HOLD "$report" || exit 1
    fi
done
cat "$qa/review-pilot.log" "$qa/review-broad.log" > "$qa/review.log"
(
    cd "$FLOPPY_DIST"
    shasum -a 256 QA/*.log QA/review-template.json Previews/*.png > QA/SHA256SUMS
    shasum -a 256 -c QA/SHA256SUMS > /dev/null
)
echo "PASS local M9 rehearsal. Field review and public release remain on hold."
