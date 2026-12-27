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
from sys import argv
from zipfile import ZIP_DEFLATED, ZipFile

with ZipFile(argv[1], "w", compression=ZIP_DEFLATED) as archive:
    for name in ("Package.swift", ".gitignore", ".github", "Sources", "Scripts", "Docs", "Samples", "README.md", "Companion", "Website",
                 "GuideService/README.md", "GuideService/worker.mjs", "GuideService/test.mjs", "GuideService/wrangler.jsonc",
                 "BoxService/README.md", "BoxService/worker.mjs", "BoxService/test.mjs", "BoxService/wrangler.jsonc"):
        root = Path(name)
        for item in sorted(root.rglob("*")) if root.is_dir() else [root]:
            if item.is_symlink():
                raise SystemExit(f"Unexpected symlink in source tree {item}")
            if item.is_file() and item.name != ".DS_Store":
                archive.write(item)
PYTHON
(cd "$destination" && zip -q "$tmp/Floppy-Recovery.zip" floppy-recover Floppy-Recovery.html)
for archive in "$tmp"/*.zip; do unzip -tq "$archive"; done
ditto -x -k "$tmp/Floppy-Mac.zip" "$tmp/unpacked"
codesign --verify --deep --strict "$tmp/unpacked/Floppy.app"
mv "$tmp"/*.zip "$destination/"
(cd "$destination" && shasum -a 256 Floppy-{Mac,Source,Recovery}.zip > Archives.sha256)
