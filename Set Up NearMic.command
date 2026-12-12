#!/bin/bash
# Install the desktop app and the signed development build for the one
# matching paired iPhone. Running with --check never installs anything.
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/build/Derived/Build/Products/Release-iphoneos/NearMic.app"
desktop="$PWD/build/NearMic.app"
target="$HOME/Applications/NearMic.app"
codesign --verify --strict --deep "$desktop"
if [[ -e "$target" ]] && ! cmp -s "$target/Contents/MacOS/NearMic" "$desktop/Contents/MacOS/NearMic"; then
    echo "A different NearMic already exists in ~/Applications. Move it aside before continuing."
    exit 1
fi
if [[ ! -f "$app/embedded.mobileprovision" ]]; then
    echo "No signed build. Open NearMic.xcodeproj and run NearMicPhone with your signing team."
    exit 1
fi
codesign --verify --strict "$app"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun devicectl list devices --json-output "$tmp/devices.json" >/dev/null
security cms -D -i "$app/embedded.mobileprovision" > "$tmp/profile.plist"
phone="$(python3 - "$tmp" <<'PY'
import datetime, json, pathlib, plistlib, sys
folder = pathlib.Path(sys.argv[1])
profile = plistlib.loads((folder / "profile.plist").read_bytes())
if profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
    sys.exit("The development profile expired. Rebuild NearMicPhone in Xcode.")
phones = []
for device in json.loads((folder / "devices.json").read_text())["result"]["devices"]:
    hw = device["hardwareProperties"]
    if (hw["deviceType"] == "iPhone" and hw["reality"] == "physical"
            and device["connectionProperties"].get("pairingState") == "paired"
            and hw["udid"] in profile.get("ProvisionedDevices", [])):
        phones.append(device)
if len(phones) != 1:
    sys.exit("Connect one eligible iPhone or select your device in Xcode and run NearMicPhone.")
print("Compatible iPhone found:", phones[0]["deviceProperties"]["name"], file=sys.stderr)
print(phones[0]["identifier"])
PY
)"
if [[ "${1:-}" == "--check" ]]; then exit 0; fi
echo "Unlock your iPhone and keep it connected."
xcrun devicectl device install app --device "$phone" "$app"
if [[ ! -e "$target" ]]; then
    mkdir -p "$HOME/Applications"
    ditto "$desktop" "$target"
fi
open "$target"
echo "Choose Install input in NearMic, then restart your Mac. Reopen NearMic and scan the code with NearMic on your phone."
