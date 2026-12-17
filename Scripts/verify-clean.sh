#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R Package.swift Scripts Sources Companion "$tmp/"
cd "$tmp"
unset FLOPPY_DIST
Scripts/build.sh
"$(swift build -c release --show-bin-path)/Checks" --cli --large --app
(cd dist && shasum -a 256 -c SHA256SUMS)
