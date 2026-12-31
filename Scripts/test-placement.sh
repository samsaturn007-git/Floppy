#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -j "${FLOPPY_BUILD_JOBS:-2}" --target Core
bin=$(swift build --show-bin-path)
xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Scripts/PlacementChecks.swift Scripts/M9Checks.swift -o .build/PlacementChecks
.build/PlacementChecks "$@"
