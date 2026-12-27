#!/bin/bash
# Offline check of this checkout's three release archives. No public network calls.
{
    set -euo pipefail
    cd "$(dirname "$0")/.."
    destination=$(cd "${FLOPPY_DIST:-$PWD/dist}" && pwd -P)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    (
        cd "$destination"
        # Recompute the full expected manifests so omitted entries also fail.
        shasum -a 256 Floppy-{Mac,Source,Recovery}.zip | diff -u Archives.sha256 -
        shasum -a 256 Floppy.app/Contents/MacOS/Floppy Floppy.app/Contents/MacOS/rclone floppy-recover floppy-agent Floppy-Recovery.html |
            diff -u SHA256SUMS -
        echo "PASS all expected archives and standalone files match their SHA-256 manifests"
        for archive in Floppy-{Mac,Source,Recovery}.zip; do
            unzip -tq "$archive"
        done
    )
    ditto -x -k "$destination/Floppy-Mac.zip" "$tmp/mac"
    ditto -x -k "$destination/Floppy-Source.zip" "$tmp/source"
    ditto -x -k "$destination/Floppy-Recovery.zip" "$tmp/recovery"
    codesign --verify --deep --strict "$destination/Floppy.app"
    codesign --verify --deep --strict "$tmp/mac/Floppy.app"
    executables="$tmp/mac/Floppy.app/Contents/MacOS"
    architectures=$(xcrun lipo -archs "$executables/Floppy")
    for tool in "$executables/rclone" "$executables/floppy-agent" "$tmp/recovery/floppy-recover"; do
        for architecture in $architectures; do
            xcrun lipo "$tool" -verify_arch "$architecture"
        done
    done
    echo "PASS Cloud Drive, desktop agent and recovery support the app architectures ($architectures)"
    diff -qr "$destination/Floppy.app" "$tmp/mac/Floppy.app"
    cmp Scripts/Info.plist "$tmp/mac/Floppy.app/Contents/Info.plist"
    # Check each slice independently so an updated native helper cannot
    # conceal an out-of-date mount or a fixture in the other architecture.
    helper="$executables/rclone"
    slices=$(xcrun lipo -archs "$helper")
    for architecture in $slices; do
        slice="$helper"
        if [[ "$slices" == *" "* ]]; then
            slice="$tmp/rclone-$architecture"
            xcrun lipo "$helper" -thin "$architecture" -output "$slice"
        fi
        python3 - "$slice" "$architecture" <<'PYTHON'
from pathlib import Path
import re, sys
helper = Path(sys.argv[1]).read_bytes()
if b'FLOPPY_STATUS_DIR' not in helper or re.search(rb'http://127\.0\.0\.1:\d+/drive/v3/', helper):
    sys.exit('Expected the live Cloud Drive helper without a fixture endpoint')
if any(marker not in helper for marker in (b'netid=ticotsord', b'FLOPPY_GOOGLE_FOLDERS', b'Floppy requires a private socket directory')):
    sys.exit('Expected the private Unix socket mount in the packaged helper')
print(f"PASS {sys.argv[2]} helper uses private mounts, includes status reporting and excludes the test server")
PYTHON
    done
    # build.sh signs the embedded agent after copying it into the app.
    # Apply the same step to a scratch copy before comparing the binaries.
    cp "$destination/floppy-agent" "$tmp/floppy-agent"
    codesign --force --sign - "$tmp/floppy-agent"
    cmp "$tmp/floppy-agent" "$tmp/mac/Floppy.app/Contents/MacOS/floppy-agent"
    ditto -x -k "$tmp/mac/Floppy.app/Contents/Resources/Floppy-Desktop.zip" "$tmp/plugin"
    cmp "$tmp/plugin/floppy-agent" "$tmp/floppy-agent"
    for manifest in plugin.json mcp.json; do cmp "Scripts/DesktopPlugin/$manifest" "$tmp/plugin/$manifest"; done
    ditto -x -k "$tmp/mac/Floppy.app/Contents/Resources/Floppy.mcpb" "$tmp/mcpb"
    cmp Scripts/DesktopPlugin/manifest.json "$tmp/mcpb/manifest.json"
    cmp "$tmp/mcpb/server/floppy-agent" "$tmp/floppy-agent"
    python3 - "$tmp/plugin" "$tmp/mcpb" <<'PYTHON'
from pathlib import Path
import json, subprocess, sys
root = Path(sys.argv[1])
assert set(p.name for p in root.iterdir()) == {'plugin.json', 'mcp.json', 'floppy-agent'}
assert json.loads((root/'plugin.json').read_text())['name'] == 'floppy'
config = json.loads((root/'mcp.json').read_text())['mcpServers']['floppy']
assert config['type'] == 'stdio' and config['args'] == ['--desktop-plugin']
command = config['command'].replace('${PLUGIN_ROOT}', str(root))
assert Path(command) == root/'floppy-agent'
calls = ''.join(json.dumps(dict(jsonrpc='2.0', id=i, method=m, params={}))+'\n'
                for i, m in enumerate(('initialize', 'tools/list'), 1))
calls += ''.join(json.dumps(dict(jsonrpc='2.0', id=i, method='tools/call',
                                 params=dict(name=name, arguments=args)))+'\n'
                 for i, (name, args) in enumerate([('list_guides', {}), ('read_guide', {'id': 'npm'})], 3))
process = subprocess.run([command, *config['args']], input=calls, capture_output=True,
                         text=True, timeout=10, check=True)
init, tools, topics, article = [json.loads(line)['result'] for line in process.stdout.splitlines()]
assert init['serverInfo']['name'] == 'Floppy' and len(tools['tools']) == 8
assert {'read_guide','list_guides'} <= {item['name'] for item in tools['tools']}
guides = json.loads(topics['content'][0]['text'])
assert len(guides) == len({g["id"] for g in guides}) >= 17
assert 'npm ci' in json.loads(article['content'][0]['text'])['text']
bundle = Path(sys.argv[2])
manifest = json.loads((bundle/'manifest.json').read_text())
server = manifest["server"]
assert server["type"] == "binary"
mcp = server["mcp_config"]
assert mcp["command"] == server["entry_point"] == "server/floppy-agent"
assert mcp["args"] == ["--desktop-plugin"]
other = subprocess.run([bundle/mcp["command"], *mcp["args"]], input=calls, capture_output=True,
                       text=True, timeout=10, check=True)
results = [json.loads(line)['result'] for line in other.stdout.splitlines()]
assert results[:2] == [init, tools]
assert json.loads(results[2]['content'][0]['text']) == guides
assert 'npm ci' in json.loads(results[3]['content'][0]['text'])['text']
print("PASS desktop plugin and MCP bundle, eight tools and built-in guides")
PYTHON
    cmp Companion/Floppy-Recovery.html "$tmp/mac/Floppy.app/Contents/Resources/Floppy-Recovery.html"
    cmp "$destination/floppy-recover" "$tmp/recovery/floppy-recover"
    cmp "$destination/Floppy-Recovery.html" "$tmp/recovery/Floppy-Recovery.html"
    cmp Companion/Floppy-Recovery.html "$tmp/recovery/Floppy-Recovery.html"
    echo "PASS signed app bundle and recovery archive match release files"

    for item in Package.swift .gitignore README.md {BoxService,GuideService}/{README.md,worker.mjs,test.mjs,wrangler.jsonc}; do cmp "$item" "$tmp/source/$item"; done
    for item in Sources Scripts Docs Samples Companion Website .github; do
        diff -qr -x .DS_Store "$item" "$tmp/source/$item"
    done
    for script in Scripts/*.sh Scripts/*.py; do
        [[ -x "$tmp/source/$script" ]] || { echo "Missing execute permission on $script" >&2; exit 1; }
    done
    echo "PASS source archive matches checkout"
    fixture="$tmp/source/Samples/RestoreDrill"
    reader="$tmp/recovery/floppy-recover"
    "$reader" "$fixture/Vault" "$fixture/Sample.floppykit" --verify
    "$reader" "$fixture/Vault" "$fixture/Sample.floppykit" "$tmp/output"
    printf 'Floppy restore drill v1\n' | cmp - "$tmp/output/Recovered/Check.txt"
    echo "PASS packaged recovery utility restored the source archive sample byte for byte"
    exit 0
}
