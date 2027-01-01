#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
# Identity must name one Developer ID Application certificate. An explicit
# distribution request never falls back to an ad hoc signature.
identity=${FLOPPY_DEVELOPER_ID:--}
signing=(--force --sign "$identity")
compiler=()
if [[ $identity != - ]]; then
    [[ "$identity" == "Developer ID Application: "* && "$config" == release && -f "${FLOPPY_STAGES:-}" ]] ||
        { echo "Expected a Developer ID Application, release configuration and reviewed placement stages." >&2; exit 1; }
    signing+=(--timestamp --options runtime)
    compiler+=(-Xswiftc -DFLOPPY_DISTRIBUTION)
elif [[ ${FLOPPY_HARDENED:-0} == 1 ]]; then
    signing+=(--timestamp=none --options runtime)
fi
helper=$(Scripts/cloud-helper.sh)
swift build -j "${FLOPPY_BUILD_JOBS:-3}" -c "$config" ${compiler[@]+"${compiler[@]}"}
bin=$(swift build -c "$config" --show-bin-path)
destination=${FLOPPY_DIST:-"$PWD/dist"}
app="$destination/Floppy.app"
mkdir -p "$app/Contents/"{Resources,MacOS} .build/art/Floppy.iconset
swift Scripts/Artwork.swift .build/art
iconutil -c icns .build/art/Floppy.iconset
cp .build/art/Floppy.icns Sources/Floppy/Resources/*.jpg Sources/Floppy/Resources/{FloppyBird.png,FloppySmall.png,UpdateKey.txt,Notices.txt,GoogleLight.png,GoogleDark.png,Microsoft.svg} "$app/Contents/Resources/"
if [[ ${FLOPPY_UNIVERSAL:-0} == 1 ]]; then
    case "$(uname -m)" in
        arm64) other=x86_64; goarch=amd64 ;;
        x86_64) other=arm64; goarch=arm64 ;;
        *) exit 1 ;;
    esac
    # SwiftPM gives SWIFTPM_BUILD_DIR precedence over --scratch-path. Keep
    # the second architecture from replacing the native slice before lipo.
    unset SWIFTPM_BUILD_DIR
    flags=(--arch "$other" -c "$config" --scratch-path ".build/cross-$other" ${compiler[@]+"${compiler[@]}"})
    swift build -j "${FLOPPY_BUILD_JOBS:-3}" "${flags[@]}"
    second=$(swift build "${flags[@]}" --show-bin-path)
    secondHelper=$(GOARCH="$goarch" CGO_ENABLED=1 CC="clang -arch $other" Scripts/cloud-helper.sh)
    xcrun lipo -create "$helper" "$secondHelper" -output "$app/Contents/MacOS/rclone"
    xcrun lipo -create "$bin/Floppy" "$second/Floppy" -output "$app/Contents/MacOS/Floppy"
    xcrun lipo -create "$bin/floppy-studio" "$second/floppy-studio" -output "$app/Contents/MacOS/floppy-studio"
    for tool in floppy-recover floppy-agent; do
        xcrun lipo -create "$bin/$tool" "$second/$tool" -output "$destination/$tool"
    done
else
    cp "$helper" "$app/Contents/MacOS/rclone"
    cp "$bin/Floppy" "$bin/floppy-studio" "$app/Contents/MacOS/"
    cp "$bin/floppy-recover" "$bin/floppy-agent" "$destination/"
fi
for tool in "$app/Contents/MacOS/"{floppy-studio,rclone} "$destination/"{floppy-agent,floppy-recover}; do
    codesign "${signing[@]}" --identifier "local.floppy.mac.${tool##*/}" "$tool"
done
cp "$destination/floppy-agent" "$app/Contents/MacOS/"
cp Companion/Floppy-Recovery.html "$destination/"
cp Companion/Floppy-Recovery.html "$app/Contents/Resources/"
companion="$app/Contents/Resources/Floppy-Tabs.zip"
rm -f "$companion"
zip -qj "$companion" Companion/Floppy-Tabs/{manifest.json,popup.html,popup.js,popup.css}
cp Scripts/Info.plist "$app/Contents/"
# A distributed desktop client is public. Include only those two fields and never
# copy an entire developer configuration, service-account key or web client.
python3 - "$app/Contents/Resources/GoogleDesktop.json" <<'PYTHON'
import json, os, re, sys
from pathlib import Path
target = Path(sys.argv[1])
source = os.environ.get("FLOPPY_GOOGLE_DESKTOP_CLIENT")
default = Path.home() / "Library/Application Support/Floppy Developer/GoogleDesktop.json"
if source is None and default.is_file():
    source = str(default)
if source:
    record = json.loads(Path(source).read_text()).get("installed", {})
    client = record.get("client_id", "")
    key = record.get("client_secret", "")
    if not (re.fullmatch(r"[A-Za-z0-9_-]{1,220}\.apps\.googleusercontent\.com", client)
            and isinstance(key,str) and 0 < len(key) < 2048 and key.isprintable()):
        sys.exit("Expected Google's Desktop application credentials.")
    target.write_text(json.dumps({"installed":{"client_id":client,"client_secret":key}}))
else:
    target.unlink(missing_ok=True)
    print("Google sign-in disabled. No Floppy desktop client was configured.",file=sys.stderr)
PYTHON
if [[ $identity != - ]]; then
    cp "$FLOPPY_STAGES" "$app/Contents/Resources/PlacementStages.json"
else
    rm -f "$app/Contents/Resources/PlacementStages.json"
fi
# The portable local plugin contains no folder paths, grants or credentials.
plugin="$app/Contents/Resources/Floppy-Desktop.zip"
rm -f "$plugin"
zip -qj "$plugin" Scripts/DesktopPlugin/{plugin,mcp}.json "$app/Contents/MacOS/floppy-agent"
# Claude Desktop uses the MCP bundle format, with the same signed agent.
bundle=$(mktemp -d "$PWD/.build/mcpb.XXXXXX")
trap 'rm -rf "$bundle"' EXIT
mkdir "$bundle/server"
cp Scripts/DesktopPlugin/manifest.json "$bundle/"
cp "$app/Contents/MacOS/floppy-agent" "$bundle/server/"
(cd "$bundle" && zip -q Floppy.mcpb manifest.json server/floppy-agent)
cp "$bundle/Floppy.mcpb" "$app/Contents/Resources/"
if [[ $identity != - || ${FLOPPY_HARDENED:-0} == 1 ]]; then
    signing+=(--entitlements Scripts/Floppy.entitlements)
fi
codesign "${signing[@]}" "$app"
codesign --verify --deep --strict "$app"
(cd "$destination" && shasum -a 256 Floppy.app/Contents/MacOS/Floppy Floppy.app/Contents/MacOS/rclone Floppy.app/Contents/MacOS/floppy-studio floppy-recover floppy-agent Floppy-Recovery.html Floppy.app/Contents/Resources/Floppy-Tabs.zip > SHA256SUMS)
echo "$app"
