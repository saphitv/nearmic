#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-$PWD/build/NearMicInput.pkg}"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
bundle="$root/NearMic.driver"
mkdir -p "$bundle/Contents/MacOS" "$(dirname "$out")"
cp Driver/Info.plist "$bundle/Contents/"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" xcrun --sdk macosx clang \
  -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -O3 -Wall -Werror -bundle \
  Driver/NearMic.c -framework CoreFoundation -o "$bundle/Contents/MacOS/NearMic"
codesign --force --sign - "$bundle"
pkgbuild --root "$root" --identifier app.nearmic.input.pkg --version 1.0 \
  --install-location /Library/Audio/Plug-Ins/HAL --ownership recommended "$out"
