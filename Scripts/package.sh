#!/bin/bash
# Run from the source tree after building and testing the local app.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=${FLOPPY_DIST:-"$PWD/dist"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
codesign --verify --deep --strict "$destination/Floppy.app"
(cd "$destination" && shasum -a 256 -c SHA256SUMS)
ditto -c -k --keepParent "$destination/Floppy.app" "$tmp/Floppy-Mac.zip"
# Set UTF-8 flags on Unicode paths for readers on other platforms.
python3 - "$tmp/Floppy-Source.zip" <<'PYTHON'
from pathlib import Path
import os
from sys import argv
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

with ZipFile(argv[1], "w", compression=ZIP_DEFLATED) as archive:
    for name in ("Package.swift", ".gitignore", ".github", "Sources", "Scripts", "Docs", "Samples", "README.md", "Companion", "Website",
                 "GuideService/README.md", "GuideService/worker.mjs", "GuideService/test.mjs", "GuideService/wrangler.jsonc",
                 "BoxService/README.md", "BoxService/worker.mjs", "BoxService/test.mjs", "BoxService/wrangler.jsonc"):
        root = Path(name)
        for item in sorted(root.rglob("*")) if root.is_dir() else [root]:
            if item.is_symlink():
                raise SystemExit(f"Unexpected symlink in source tree {item}")
            if item.is_file() and item.name != ".DS_Store" and "__pycache__" not in item.parts:
                # The synthetic drill is the only recovery key in source. Reject local
                # signing, field, account and environment material even if untracked.
                if ((item.suffix.lower() in {".key", ".pem", ".p8", ".p12", ".mobileprovision", ".sqlite",
                                            ".floppykit", ".session", ".keychain-db", ".log", ".cer", ".der"}
                     and item != Path("Samples/RestoreDrill/Sample.floppykit"))
                    or item.name.lower().startswith((".env", ".dev.vars", "client_secret", "googledesktop."))
                    or item.name.lower() in {"accounts.json", "connections.conf", "live.json", "credentials.json"}
                    or any(item.resolve() == Path(os.environ[k]).resolve() for k in
                           ("FLOPPY_GOOGLE_DESKTOP_CLIENT", "FLOPPY_STAGES", "FLOPPY_M9_REVIEW") if os.environ.get(k))):
                    raise SystemExit("Remove private release or test material from source directories before packaging")
                if item.parent == Path("Scripts") and item.suffix == ".py" and item.read_bytes().startswith(b"#!"):
                    # Keep the source checkout untouched when a local fixture lacks its executable bit.
                    info = ZipInfo.from_file(item)
                    info.external_attr |= 0o100 << 16
                    archive.writestr(info, item.read_bytes(), compress_type=ZIP_DEFLATED)
                else:
                    archive.write(item)
PYTHON
(cd "$destination" && zip -q "$tmp/Floppy-Recovery.zip" floppy-recover Floppy-Recovery.html)
for archive in "$tmp"/*.zip; do unzip -tq "$archive"; done
ditto -x -k "$tmp/Floppy-Mac.zip" "$tmp/unpacked"
codesign --verify --deep --strict "$tmp/unpacked/Floppy.app"
mv "$tmp"/*.zip "$destination/"
(cd "$destination" && shasum -a 256 Floppy-{Mac,Source,Recovery}.zip > Archives.sha256)
node Scripts/sign-update.mjs mac "$destination" --if-configured
