#!/bin/bash
# Build public downloads in isolation from any personal signing products.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
out="$PWD/build/downloads"
mkdir -p "$out"
# Normal Xcode builds keep a debug map with the builder's absolute paths.
args=(-project NearMic.xcodeproj -configuration Release -derivedDataPath "$work/Derived"
      DEBUG_INFORMATION_FORMAT= GCC_GENERATE_DEBUGGING_SYMBOLS=NO
      DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=non-global)
products="$work/Derived/Build/Products"

echo "Building for Apple silicon and Intel Macs…"
xcodebuild "${args[@]}" -scheme NearMicMac -destination 'generic/platform=macOS' \
    ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' CODE_SIGN_IDENTITY=- build
root="$work/root"
mac="$root/Applications/NearMic.app"
mkdir -p "$root/Applications"
ditto "$products/Release/NearMic.app" "$mac"
# Use the same driver package as the Mac app's Install input button.
pkgutil --expand-full "$mac/Contents/Resources/NearMicInput.pkg" "$work/input"
driver="$root/Library/Audio/Plug-Ins/HAL/NearMic.driver"
ditto "$work/input/Payload/NearMic.driver" "$driver"
for bundle in "$mac" "$driver"; do
    codesign --verify --deep --strict "$bundle"
    for cpu in arm64 x86_64; do lipo "$bundle/Contents/MacOS/NearMic" -verify_arch "$cpu"; done
done

# Pin the two destinations. Never relocate a bundle into an old build or copy
# in the user's home folder, and replace the entire bundle when upgrading.
pkgbuild --analyze --root "$root" "$work/components.plist"
python3 - "$work/components.plist" <<'PY'
import pathlib, plistlib, sys
p = pathlib.Path(sys.argv[1])
items = plistlib.loads(p.read_bytes())
for item in items:
    item.update(BundleIsRelocatable=False, BundleOverwriteAction="upgrade")
p.write_bytes(plistlib.dumps(items))
PY
version="$(plutil -extract CFBundleShortVersionString raw "$mac/Contents/Info.plist")"
pkgbuild --root "$root" --component-plist "$work/components.plist" \
    --install-location / --ownership recommended --identifier app.nearmic.mac.pkg \
    --version "$version" "$work/Components.pkg"
productbuild --distribution Scripts/Installer/Distribution.xml --package-path "$work" \
    --resources Scripts/Installer/Resources "$work/NearMic-Mac.pkg"

echo "Building the iPhone app for local signing…"
xcodebuild "${args[@]}" -scheme NearMicPhone -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
mkdir -p "$work/Payload"
phone="$work/Payload/NearMic.app"
ditto "$products/Release-iphoneos/NearMic.app" "$phone"
test -x "$phone/NearMic"
test -x "$phone/PlugIns/NearMicActivity.appex/NearMicActivity"
if find "$work/Payload" \( -name '*.mobileprovision' -o -name '_CodeSignature' \) -print | grep .; then
    echo "Refusing to package personal signing files." >&2
    exit 1
fi
if LC_ALL=C grep -aFl -e "$HOME/" -e "$PWD/" "$mac/Contents/MacOS/NearMic" \
    "$driver/Contents/MacOS/NearMic" "$phone/NearMic" "$phone/PlugIns/NearMicActivity.appex/NearMicActivity"; then
    echo "Refusing to publish binaries containing local build paths." >&2
    exit 1
fi
(cd "$work" && COPYFILE_DISABLE=1 /usr/bin/zip -q -r -X NearMic-iPhone.ipa Payload)
(cd "$work" && shasum -a 256 NearMic-Mac.pkg NearMic-iPhone.ipa > SHA256SUMS)
cp "$work"/{NearMic-Mac.pkg,NearMic-iPhone.ipa,SHA256SUMS} "$out/"
echo "Downloads ready in $out"
