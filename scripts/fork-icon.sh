#!/bin/bash
set -euo pipefail

# Zeichnet das App-Icon des Forks neu, nach einer Änderung an Fork/BlitzT.swift.
cd "$(dirname "$0")/.."
ICONS="BlitztextMac/Fork/ForkAssets.xcassets/BlitzT.appiconset"
TOOL="$(mktemp -d)/fork-icon"
mkdir -p "$ICONS"
swiftc -parse-as-library BlitztextMac/Fork/BlitzT.swift scripts/fork-icon.swift -o "$TOOL"
"$TOOL" "$ICONS"
echo "Icons geschrieben: $ICONS"
