#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
args=(-project NearMic.xcodeproj -configuration Release -derivedDataPath build/Derived)
xcodebuild "${args[@]}" -scheme NearMicMac -destination "platform=macOS,arch=$(uname -m)" build
ditto build/Derived/Build/Products/Release/NearMic.app build/NearMic.app
codesign --verify --deep --strict build/NearMic.app
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  signing=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
else
  signing=(CODE_SIGNING_ALLOWED=NO)
fi
xcodebuild "${args[@]}" -scheme NearMicPhone -destination 'generic/platform=iOS' "${signing[@]}" build
