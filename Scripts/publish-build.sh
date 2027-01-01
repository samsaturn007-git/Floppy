#!/bin/bash
# Publish the exact artifacts generated for one platform from the current checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
platform=${1:-}
folder=${2:?Usage: Scripts/publish-build.sh mac|windows package-directory notes.md}
notes=${3:?Provide Markdown release notes}
repo=samsaturn007-git/Floppy
commit=$(git rev-parse HEAD)
[[ -z $(git status --porcelain) && $(git ls-remote origin refs/heads/main | cut -f1) == "$commit" ]] ||
  { echo 'Push the release commit to main first.' >&2; exit 1; }
case "$platform" in
  mac)
    version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
    tag=$(plutil -extract FloppyReleaseTag raw Scripts/Info.plist)
    title="Floppy $version for Mac"
    files=("Floppy-$version.dmg" "Floppy-$version.dmg.sha256" "Floppy-$version.sha256"
      Floppy-Mac.zip Floppy-Source.zip Floppy-Recovery.zip Floppy-Recovery.html Floppy-Desktop.zip Floppy.mcpb)
    (cd "$folder" && shasum -a 256 -c "Floppy-$version.sha256" && shasum -a 256 -c "Floppy-$version.dmg.sha256")
    ;;
  windows)
    version=$(node -p 'require("./Windows/package.json").version')
    tag="v${version%-rc.*}-windows${version#"${version%-rc.*}"}"
    title="Floppy ${version%-rc.*} for Windows · x64"
    files=(Floppy-Setup-x64.exe Floppy-Windows-x64.zip Floppy-Windows-Source.zip SHA256SUMS)
    (cd "$folder" && shasum -a 256 -c SHA256SUMS)
    ;;
  *) echo 'Specify mac or windows.' >&2; exit 1 ;;
esac
if [[ "$tag" == *-rc.* ]]; then title="$title · RC${tag##*.}"; fi
files+=(Floppy-Update.json)
paths=()
for name in "${files[@]}"; do test -s "$folder/$name"; paths+=("$folder/$name"); done
node - "$folder" "$tag" "$platform" <<'JS'
const fs=require('node:fs'), crypto=require('node:crypto'), assert=require('node:assert/strict')
const [folder,tag,platform]=process.argv.slice(2)
const key=fs.readFileSync('Sources/Floppy/Resources/UpdateKey.txt','utf8').trim()
const publicKey=crypto.createPublicKey({key:{kty:'OKP',crv:'Ed25519',x:Buffer.from(key,'base64').toString('base64url')},format:'jwk'})
const envelope=JSON.parse(fs.readFileSync(folder+'/Floppy-Update.json'))
const data=Buffer.from(envelope.payload,'base64')
assert(crypto.verify(null,data,publicKey,Buffer.from(envelope.signature,'base64')))
const item=JSON.parse(data)
assert.equal(item.platform,platform)
assert.equal(item.tag,tag)
assert.equal(item.asset,platform==='mac'?'Floppy-Mac.zip':'Floppy-Setup-x64.exe')
const bytes=fs.readFileSync(folder+'/'+item.asset)
assert.equal(item.bytes,bytes.length)
assert.equal(item.sha256,crypto.hash('sha256',bytes))
JS
gh release create "$tag" --repo "$repo" --draft --prerelease --latest=false --target "$commit" \
  --title "$title" --notes-file "$notes" "${paths[@]}"
python3 - "$repo" "$commit" "$tag" "${paths[@]}" <<'PY'
from pathlib import Path
import hashlib, json, subprocess, sys
repo,commit,tag,*paths=sys.argv[1:]
release=json.loads(subprocess.check_output(['gh','release','view',tag,'--repo',repo,'--json','assets,targetCommitish,isDraft']))
if not release['isDraft'] or release['targetCommitish']!=commit:
    sys.exit('Unexpected release target.')
assets={a['name']:a for a in release['assets']}
if len(assets)!=len(paths): sys.exit('Unexpected GitHub asset count.')
for name in paths:
    path=Path(name)
    asset=assets[path.name]
    with path.open('rb') as f:
        digest=hashlib.file_digest(f,'sha256').hexdigest()
    if asset['state']!='uploaded' or asset['size']!=path.stat().st_size or asset['digest']!='sha256:'+digest:
        sys.exit('GitHub asset mismatch: '+path.name)
    print('PASS GitHub SHA-256',path.name)
PY
gh release edit "$tag" --repo "$repo" --draft=false --prerelease --latest=false
