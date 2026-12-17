#!/bin/bash
# Run locally from an unpacked source archive. Only the supplied synthetic kit is used.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sw_vers -productVersion
uname -m
swift --version
cp -R Package.swift Scripts Sources Companion "$tmp/"
drill="$PWD/Samples/RestoreDrill"
cd "$tmp"
unset FLOPPY_DIST
Scripts/build.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
dist/floppy-recover "$drill/Vault" "$drill/Sample.floppykit" --verify
dist/floppy-recover "$drill/Vault" "$drill/Sample.floppykit" "$tmp/out"
printf 'Floppy restore drill v1\n' | cmp - "$tmp/out/Recovered/Check.txt"
echo "PASS byte comparison against the source archive's prebuilt vault"
"$(swift build -c release --show-bin-path)/Checks" --cli --app --finder
echo "PASS local automated drill. Record the test machine separately."
