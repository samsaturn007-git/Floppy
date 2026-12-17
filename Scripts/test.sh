#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin=$(swift build --show-bin-path)
"$bin/Checks" --cli "$@"
if [[ -f "$bin/Core.o" ]]; then
    xcrun swiftc -swift-version 5 -parse-as-library -I "$bin" "$bin/Core.o" Sources/Floppy/{Model,Design,Schedules,Desktop,Media,Network,CloudForm,SharePanel}.swift Scripts/FlowCheck.swift -o .build/FlowCheck
    .build/FlowCheck
fi
