#!/bin/zsh
# Usage: scripts/preview-shot.sh -herdiePreviewTerminal path/to/terminal.png
# Builds the app, installs it on the iPhone 17e simulator, opens a DEBUG preview screen and saves a screenshot.
set -euo pipefail
SIM=B7186689-220D-4A4A-AEE9-B8BAE52B748E
ROOT=${0:A:h:h}
OUT=${2:a}
DD="${HERDIE_DD:-$ROOT/.worktrees/_bench/dd}"
cd "$ROOT/App"
xcodegen generate >/dev/null
xcodebuild build -project Herdie.xcodeproj -scheme Herdie -destination "id=$SIM" -derivedDataPath "$DD" -quiet
xcrun simctl boot $SIM 2>/dev/null || true
xcrun simctl bootstatus $SIM -b >/dev/null
xcrun simctl install $SIM "$DD/Build/Products/Debug-iphonesimulator/Herdie.app"
xcrun simctl terminate $SIM dev.herdie.Herdie 2>/dev/null || true
xcrun simctl launch $SIM dev.herdie.Herdie "$1" >/dev/null
sleep 4
mkdir -p "${OUT:h}"
xcrun simctl io $SIM screenshot "$OUT" >/dev/null
xcrun simctl terminate $SIM dev.herdie.Herdie
echo "$OUT"
