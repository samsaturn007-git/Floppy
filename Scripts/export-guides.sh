#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat Sources/Core/Guides.swift > "$work/export.swift"
cat >> "$work/export.swift" <<'SWIFT'
import Foundation
let rows = FloppyGuides.all.map { ["id": $0.id, "title": $0.title, "text": $0.text] }
let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
print("// Generated from Sources/Core/Guides.swift by Scripts/export-guides.sh")
print("globalThis.floppyGuides = " + String(decoding: data, as: UTF8.self))
SWIFT
swift "$work/export.swift" > "$work/guides.js"
if [[ ${1:-} == --check ]]; then
  cmp "$work/guides.js" Website/guides.js
  echo "PASS generated website guides match the app catalog"
else
  cp "$work/guides.js" Website/guides.js
fi
