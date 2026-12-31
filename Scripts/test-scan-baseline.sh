#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=debug
if [[ ${1:-} == --r1 ]]; then config=release; fi
swift build -j "${FLOPPY_BUILD_JOBS:-2}" -c "$config" --target Core
bin=$(swift build -c "$config" --show-bin-path)
xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Scripts/ScanBaseline.swift -o .build/ScanBaseline
.build/ScanBaseline "$@"
