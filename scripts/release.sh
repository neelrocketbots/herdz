#!/bin/zsh
# Usage: scripts/release.sh [--upload] [--build-number N]
#                           [--api-key-path AuthKey.p8 --api-key-id ID --api-issuer ISSUER]
# Archives a Release build of Herdz and exports a signed App Store .ipa.
#   Without --upload it only writes the .ipa locally (safe dry run).
#   With --upload it sends the build to App Store Connect / TestFlight.
# Auth: locally, the Apple ID signed in to Xcode (Settings > Accounts). In CI, an App Store Connect
# API key (all three --api-* options); it also lets -allowProvisioningUpdates manage the profiles.
# Build number: --build-number, else $BUILD_NUMBER, else a UTC timestamp (always increasing).
# SIGN_IDENTITY (e.g. "Apple Distribution") archives with that identity instead of Xcode's default
# development one; CI sets it because its keychain only holds the distribution certificate.
set -euo pipefail

UPLOAD=0
KEY_PATH="" KEY_ID="" KEY_ISSUER=""
BUILD_NUMBER=${BUILD_NUMBER:-}
while (( $# )); do
  case $1 in
    --upload) UPLOAD=1 ;;
    --build-number) BUILD_NUMBER=$2; shift ;;
    --api-key-path) KEY_PATH=$2; shift ;;
    --api-key-id) KEY_ID=$2; shift ;;
    --api-issuer) KEY_ISSUER=$2; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
BUILD_NUMBER=${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}
[[ $BUILD_NUMBER == <-> ]] || { echo "build number must be an integer: $BUILD_NUMBER" >&2; exit 2; }

AUTH=()
if [[ -n $KEY_PATH$KEY_ID$KEY_ISSUER ]]; then
  [[ -n $KEY_PATH && -n $KEY_ID && -n $KEY_ISSUER ]] || { echo "--api-key-path, --api-key-id and --api-issuer go together" >&2; exit 2; }
  [[ -f $KEY_PATH ]] || { echo "API key not found: $KEY_PATH" >&2; exit 2; }
  AUTH=(-authenticationKeyPath "${KEY_PATH:a}" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$KEY_ISSUER")
fi

SIGN=()
[[ -n ${SIGN_IDENTITY:-} ]] && SIGN=(CODE_SIGN_IDENTITY="$SIGN_IDENTITY")

ROOT=${0:A:h:h}
# Output goes under the main checkout's bench dir, even when run from a worktree.
MAIN=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)
OUT=${RELEASE_OUT:-${MAIN:h}/.worktrees/_bench/release}/$BUILD_NUMBER
ARCHIVE="$OUT/Herdz.xcarchive"
if (( UPLOAD )); then
  OPTIONS="$ROOT/scripts/ExportOptions-upload.plist"
else
  OPTIONS="$ROOT/scripts/ExportOptions-export.plist"
fi

echo "Herdz build $BUILD_NUMBER -> $OUT"
mkdir -p "$OUT"
cd "$ROOT/App"
xcodegen generate >/dev/null

xcodebuild archive \
  -project Herdz.xcodeproj \
  -scheme Herdz \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -derivedDataPath "${OUT:h}/dd" \
  -allowProvisioningUpdates "${AUTH[@]}" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${SIGN[@]}" \
  -quiet

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$OPTIONS" \
  -exportPath "$OUT/export" \
  -allowProvisioningUpdates "${AUTH[@]}"

if (( UPLOAD )); then
  echo "Uploaded build $BUILD_NUMBER. It appears in App Store Connect > TestFlight once processed."
else
  echo "IPA: $OUT/export/Herdz.ipa (not uploaded; pass --upload to send it)"
fi
