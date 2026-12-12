#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
echo "NearMic  •  iPhone, iPad and Mac setup"
if ! xcrun --find devicectl >/dev/null 2>&1 && [[ -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --find devicectl >/dev/null 2>&1 || ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
    echo "Install Xcode from the Mac App Store, open it and finish setup with iOS support."
    echo "In Xcode → Settings → Accounts, sign in with your Apple Account. Then try again."
    exit 1
fi
exec xcrun python3 -u Scripts/setup.py "$@"
