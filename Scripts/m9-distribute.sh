#!/bin/bash
# A local rehearsal is the default. Only --submit sends signed binaries to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M9_LOW_PRIORITY:-} != 1 ]]; then
    export FLOPPY_M9_LOW_PRIORITY=1
    exec /usr/bin/nice -n 19 /usr/sbin/taskpolicy -b -c utility /bin/bash "$PWD/Scripts/m9-distribute.sh" "$@"
fi
export FLOPPY_UNIVERSAL=1 FLOPPY_HARDENED=1 FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2
mode=${1:---rehearse}
case "$mode:$#" in
    --rehearse:0|--rehearse:1)
        unset FLOPPY_DEVELOPER_ID FLOPPY_STAGES
        export FLOPPY_GOOGLE_DESKTOP_CLIENT=''
        ;;
    --submit:2)
        [[ "${FLOPPY_DEVELOPER_ID:-}" == "Developer ID Application: "* &&
           -n "${FLOPPY_NOTARY_PROFILE:-}" && -f "${FLOPPY_GOOGLE_DESKTOP_CLIENT:-}" ]] ||
            { echo "HOLD · configure the identity, Keychain profile and desktop registration" >&2; exit 1; }
        security find-identity -v -p codesigning | grep -Fq "\"$FLOPPY_DEVELOPER_ID\"" ||
            { echo "HOLD · no matching Developer ID" >&2; exit 1; }
        xcrun --find notarytool >/dev/null
        xcrun --find stapler >/dev/null
        ;;
    *) echo "usage: Scripts/m9-distribute.sh [--rehearse | --submit PILOT_REVIEW.json]" >&2; exit 2 ;;
esac
mkdir -p dist
export FLOPPY_DIST
FLOPPY_DIST=$(mktemp -d "$PWD/dist/Mac-M9-XXXXXX")
echo "Private candidate in $FLOPPY_DIST"
qa="$FLOPPY_DIST/QA"
mkdir "$qa"
if [[ $mode == --submit ]]; then
    export FLOPPY_M9_REVIEW="$2" FLOPPY_STAGES="$qa/PlacementStages.json"
    Scripts/m9-release.py pilot "$2" --stages "$FLOPPY_STAGES" | tee "$qa/pilot.log"
fi
Scripts/build.sh release
app="$FLOPPY_DIST/Floppy.app"
notarize() {
    local file=$1 label=$2 result="$qa/$2.json" request
    xcrun notarytool submit "$file" --keychain-profile "$FLOPPY_NOTARY_PROFILE" --wait --output-format json > "$result"
    request=$(plutil -extract id raw "$result")
    xcrun notarytool log "$request" --keychain-profile "$FLOPPY_NOTARY_PROFILE" "$qa/$label-log.json"
    [[ $(plutil -extract status raw "$result") == Accepted ]] || { echo "HOLD · review $label-log.json"; exit 1; }
}
if [[ $mode == --submit ]]; then
    Scripts/m9-audit.py --distribution
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    mkdir "$work/submit"
    ditto "$app" "$work/submit/Floppy.app"
    cp "$FLOPPY_DIST/"{floppy-recover,floppy-agent} "$work/submit/"
    ditto -c -k --keepParent "$work/submit" "$work/submit.zip"
    notarize "$work/submit.zip" applications
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    syspolicy_check distribution "$app"
    spctl --assess --type execute --verbose=4 "$app"
else
    Scripts/m9-audit.py
fi
Scripts/package.sh
Scripts/verify-artifacts.sh
Scripts/package-dmg.sh
if [[ $mode == --submit ]]; then
    dmg="$FLOPPY_DIST/Floppy-$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist).dmg"
    notarize "$dmg" image
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    hdiutil verify -quiet "$dmg"
    codesign --verify --strict "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
    (cd "$FLOPPY_DIST" && shasum -a 256 "${dmg##*/}" > "${dmg##*/}.sha256" && shasum -a 256 -c "${dmg##*/}.sha256")
    echo "Notarized private candidate. Review both Apple logs, pilot evidence and distribution rights."
else
    echo "Development rehearsal only. No Developer ID or notarization."
fi
