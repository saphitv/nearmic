#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
Scripts/driver.sh "$out/input.pkg"
pkgutil --expand-full "$out/input.pkg" "$out/expanded"
driver="$(find "$out/expanded" -name NearMic.driver -type d | head -1)"
codesign --verify --strict "$driver"
clang -Wall -Werror Tests/Audio.c Phone/Capture.c -framework CoreFoundation -o "$out/audio"
"$out/audio" "$driver/Contents/MacOS/NearMic"
swiftc Shared/{Transport,Pairing}.swift Tests/main.swift -o "$out/test"
"$out/test"
swiftc Shared/{Transport,Pairing,Pairings,Status}.swift Phone/Sender.swift Mac/Receiver.swift Tests/Flow.swift -o "$out/flow"
"$out/flow"
swiftc Phone/MuteCue.swift Tests/Cues.swift -o "$out/cues"
"$out/cues"
python3 -B Tests/Setup.py
