#!/bin/bash
set -euo pipefail

# Baut den Fork für Apple Silicon und führt alle Unit-Tests aus.
cd "$(dirname "$0")/../BlitztextMac"
LOG="$(mktemp -t blitztext-tests)"
xcodegen generate --quiet --spec fork.yml
if xcodebuild -project BlitztextMac.xcodeproj -scheme BlitztextMac -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$HOME/Library/Caches/blitztext-build/tests" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    test > "$LOG" 2>&1; then
    echo "TESTS GRÜN: $(grep -E 'Executed [0-9]+ tests' "$LOG" | tail -1 | xargs)"
else
    grep -E '\.swift:[0-9]+.*error:|missing Metal Toolchain|\*\* ' "$LOG" | sort -u | head -30
    echo "TESTS ROT, vollständiges Protokoll: $LOG"
    exit 1
fi
