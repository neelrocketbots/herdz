#!/bin/zsh
# Usage: scripts/preview-shot.sh -herdzPreviewTerminal path/to/terminal.png
# Builds the app, installs it on the simulator in $HERDZ_SIM, opens a DEBUG preview screen and saves a screenshot.
set -euo pipefail
SIM=${HERDZ_SIM:?set HERDZ_SIM to a simulator UDID}
ROOT=${0:A:h:h}
OUT=${2:a}
DD="${HERDZ_DD:-$ROOT/.worktrees/_bench/dd}"
cd "$ROOT/App"
xcodegen generate >/dev/null
xcodebuild build -project Herdz.xcodeproj -scheme Herdz -destination "id=$SIM" -derivedDataPath "$DD" -quiet
xcrun simctl boot $SIM 2>/dev/null || true
xcrun simctl bootstatus $SIM -b >/dev/null
xcrun simctl install $SIM "$DD/Build/Products/Debug-iphonesimulator/Herdz.app"
xcrun simctl terminate $SIM io.herdz.app 2>/dev/null || true
xcrun simctl launch $SIM io.herdz.app "$1" >/dev/null
sleep 4
mkdir -p "${OUT:h}"
xcrun simctl io $SIM screenshot "$OUT" >/dev/null
xcrun simctl terminate $SIM io.herdz.app
echo "$OUT"
