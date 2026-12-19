#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cp -R "${1:?Specify the downloaded Interop directory}/." "$scratch/"
mkdir "$scratch/MacOutput"
xcrun swiftc -swift-version 5 -I ../.build/release ../.build/release/Core.o tests/Interop.swift -o "$scratch/test-interop"
"$scratch/test-interop" verify "$scratch"
echo "PASS Swift recovery of Windows-created vault and shares"
