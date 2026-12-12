#!/bin/bash
# Inspect the actual release files without touching /Applications, Core Audio or a phone.
set -euo pipefail
cd "$(dirname "$0")/.."
downloads="${1:-$PWD/build/downloads}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
(cd "$downloads" && shasum -a 256 -c SHA256SUMS)
pkgutil --expand-full "$downloads/NearMic-Mac.pkg" "$work/pkg"
payload="$work/pkg/Components.pkg/Payload"
app="$payload/Applications/NearMic.app"
driver="$payload/Library/Audio/Plug-Ins/HAL/NearMic.driver"
test "$(plutil -extract LSUIElement raw "$app/Contents/Info.plist")" = true
test -f "$app/Contents/Resources/AppIcon.icns"
for bundle in "$app" "$driver"; do
    codesign --verify --deep --strict "$bundle"
    for cpu in arm64 x86_64; do lipo "$bundle/Contents/MacOS/NearMic" -verify_arch "$cpu"; done
done
clang -Wall -Werror Tests/Audio.c Phone/Capture.c -framework CoreFoundation -o "$work/audio"
"$work/audio" "$driver/Contents/MacOS/NearMic"
/usr/bin/unzip -q "$downloads/NearMic-iPhone.ipa" -d "$work/ipa"
phone="$work/ipa/Payload/NearMic.app"
activity="$phone/PlugIns/NearMicActivity.appex"
test "$(plutil -extract CFBundleIdentifier raw "$phone/Info.plist")" = app.nearmic.phone
test "$(plutil -extract CFBundleIdentifier raw "$activity/Info.plist")" = app.nearmic.phone.activity
test "$(plutil -extract NSSupportsLiveActivities raw "$phone/Info.plist")" = true
for plist in "$phone/Info.plist" "$activity/Info.plist"; do
    test "$(plutil -extract UIDeviceFamily.0 raw "$plist")" = 1
    test "$(plutil -extract UIDeviceFamily.1 raw "$plist")" = 2
done
for exec in "$phone/NearMic" "$activity/NearMicActivity"; do
    test -x "$exec"
    lipo "$exec" -verify_arch arm64
done
test -z "$(find "$work/ipa" \( -name '*.mobileprovision' -o -name '_CodeSignature' \) -print)"
echo "PASS  Universal Mac package and unsigned iPhone app with Live Activity"
