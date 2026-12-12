# NearMic guide

[Back to NearMic](../README.md)

## Mac

1. [Download NearMic for Mac](https://github.com/saphitv/nearmic/releases/latest/download/NearMic-Mac.pkg) on an Intel or Apple silicon Mac running macOS 14 or newer. Quit any running copy of NearMic.
2. Open the package and follow the installer. It needs administrator approval to install NearMic in Applications and the virtual input in `/Library/Audio/Plug-Ins/HAL/NearMic.driver`.
3. Restart once to load the input, then open **Applications → NearMic**. Leave its QR code on screen.

Closing the window keeps NearMic running in the menu bar. Click the blue waveform icon to check the connection, mute, reopen the window or quit. NearMic stays out of the Dock.

**If macOS blocks the installer** — The package is unsigned and hasn’t been notarized by Apple. Only proceed if you trust this project and downloaded the file from [this repository’s releases](https://github.com/saphitv/nearmic/releases/latest). After trying to open it, use **System Settings → Privacy & Security → Open Anyway** for this package if offered. [Apple explains the risks and steps](https://support.apple.com/en-us/102445). If your Mac reports malware or a damaged file, stop. Never disable Gatekeeper.

To check a download for corruption, save [SHA256SUMS](https://github.com/saphitv/nearmic/releases/latest/download/SHA256SUMS) beside it and run `shasum -a 256 -c SHA256SUMS --ignore-missing` in that folder.

## iPhone

NearMic requires iOS 17 or newer. The IPA is an unsigned app archive. Tapping the file alone won’t install it. Choose **one** signing method and keep using it for updates.

### AltStore Classic

This option avoids installing Xcode. AltStore Classic is a third-party tool that uses your Apple Account to sign apps. If you prefer signing directly with Apple, use [Xcode setup](#xcode-setup).

1. Follow [AltStore Classic’s Mac setup](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) once. Install AltServer on your Mac and AltStore Classic on your iPhone. Enable Developer Mode on your phone when prompted.
2. Leave AltServer running. On the iPhone, [download NearMic-iPhone.ipa](https://github.com/saphitv/nearmic/releases/latest/download/NearMic-iPhone.ipa) to Files. In **AltStore Classic → My Apps**, tap **+** and select the file. Keep the extension if prompted so the Live Activity works.
3. Open NearMic on the phone and [pair your Mac](#pair-your-mac).

### Renewal

The Mac app has no weekly renewal. On iPhone, iOS blocks launch when the provisioning profile expires. There’s no “Open Anyway” option for an expired profile. Each user renews their own installation. The GitHub release can stay the same.

- **AltStore Classic** — Free signing lasts seven days. [Start AltServer at login](https://faq.altstore.io/altstore-classic/altserver) and keep your Mac reachable over Wi-Fi with Wi-Fi syncing enabled, or connect by cable. AltStore [tries to refresh in the background](https://faq.altstore.io/altstore-classic/your-altstore). Check **My Apps** and tap **Refresh All** if expiry is near.
- **Xcode** — Apple documents a [seven-day limit for free Personal Teams](https://developer.apple.com/help/account/basics/about-your-developer-account/). Setup reports the profile and certificate dates for your signed build when available. Plan to rerun setup before the earlier date. Use the same Apple team and keep the existing app installed to preserve pairings. If it already expired, reconnect your iPhone and rerun setup.

## Xcode setup

This option can install both apps from source. If you already installed the Mac package, setup keeps that copy and only installs the mobile app.

1. Install [Xcode](https://apps.apple.com/app/xcode/id497799835) 16 or newer with iOS support. Open it, finish setup and sign in under **Xcode → Settings → Accounts**. A free Personal Team works.
2. Connect your unlocked iPhone or iPad by cable, tap **Trust**, and let Xcode finish pairing. Enable **Settings → Privacy & Security → Developer Mode** on the device and confirm after restarting. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
3. [Download the source ZIP](https://github.com/saphitv/nearmic/archive/refs/heads/main.zip), extract it, and double-click **Set Up NearMic.command** on the Mac. Review the selected device and team, then press Return. Xcode handles signing. The script never asks for your Apple password.
4. If the Mac app shows **Install input**, click it, approve the installer and restart once. If the iPhone asks you to trust your developer profile, open **Settings → General → VPN & Device Management** and verify your own account.

Keep the extracted folder for [renewal](#renewal). To check prerequisites without installing, run `"./Set Up NearMic.command" --check` in that folder.

### Building from source

If automatic setup cannot find your team, open `NearMic.xcodeproj` in Xcode. Choose your team for **NearMicPhone** and **NearMicActivity** under Signing & Capabilities. Give the project’s **NEARMIC_PHONE_ID** build setting a unique value such as `com.yourname.nearmic`. The extension adds its suffix automatically. Run **NearMicPhone** on the connected iPhone or iPad. Run **NearMicMac** if you still need the Mac app.

For development, run `Scripts/test.sh` and `Scripts/build.sh`. Set `DEVELOPMENT_TEAM` to sign the iPhone build. For redistribution, `Scripts/release.sh` builds both downloads in isolation, then `Tests/Downloads.sh` verifies them. If adding files, edit `project.yml` and run `xcodegen generate`.

## Pair your Mac

On the same Wi-Fi, allow Local Network on both devices. Open NearMic on the iPhone, allow Camera, scan the Mac’s QR code and grant Microphone access. Keep the QR code private. Select **NearMic** as the microphone in your Mac app. Reopen that app if its input list predates installation.

## Switching microphones

With NearMic 1.4 on both sides, one Mac can remember several iPhones and iPads. Click the Mac menu bar icon, choose **Pair Another Device**, then scan the new code in NearMic on the other device. Use **Add Mac** in the mobile app if it already has a pairing.

The first device to connect is selected. Later devices show **Standby** and send no audio to this Mac. Pick a ready device in the menu bar or click the button below the microphone to switch. Reopen NearMic on a sleeping device if it appears offline. Each Mac selects independently.

**Automatic fallback** is off by default. With two or more devices paired, you can enable it from the button below the microphone. If the selected device disconnects, the Mac switches to the earliest connected standby device. Mac mute survives a switch. **Forget** removes only that pairing.

## Using several Macs

- For each additional Mac, install and open the Mac app and its input. In NearMic on the iPhone tap the device button below the microphone, then **Add Mac**, and scan that Mac’s code. The first pairing stays active during setup. Existing 1.0 keys are recognized on upgrade. Use version 1.1 or later on both sides for multi-Mac pairing and removal.
- Leave NearMic running in each Mac’s menu bar. Optionally enable **Open at Login**. Opening the iPhone app reconnects to all available paired Macs. Tap the device button below the microphone on the phone for individual names and status.
- The phone mutes all Macs. A Mac’s mute affects only its own input. Mutes persist. A live session can keep streaming while the phone is locked. The iOS audio session stays active for immediate unmute, so the orange microphone indicator may remain visible. Quit the phone app to stop capture completely.
- To remove just one Mac, tap the device button on the phone and choose **Forget** next to the Mac. Alternatively choose **Forget** next to the device on that Mac. Audio to that Mac stops immediately. Both apps remove the pairing once they can reach each other. Other Macs keep receiving audio. A dropped connection alone never erases a pairing.
- If a device was offline when forgotten, open both apps on the same local network to complete removal. The initiating device deletes the audio key and retains only a deletion-specific secret until the other side acknowledges. This secret cannot authenticate an audio stream.

## Controls and Live Activity

- Tap the device button below the microphone on either device to pick Glacier, Iris, Ember, Graphite or Pearl. Each device remembers its color. On the Mac this panel also contains **Open at Login**.
- On iPhone, **Haptic Feedback** is on by default. Turn on **Mute & Unmute Sounds** for a falling tone on mute and a rising tone on unmute. NearMic briefly holds back audio while a cue plays. **App Permissions** opens iOS Settings.
- Starting with iPhone version 1.3, **Live Activity** is on by default. Open NearMic and wait for a connection before locking the phone. Allow Live Activities if iOS asks. The Lock Screen and Dynamic Island show the current session. The card shows the number of Macs receiving audio when live and the number of Macs that selected this device when paused or muted. It contains no Mac names or audio. Mute and Unmute affect all Macs and require device authentication.
- The card follows interruptions and ends when the last Mac disconnects or switches away. Turning off **Live Activity** or dismissing the card leaves the audio session unchanged. Locking the phone permits background audio. Powering it off stops capture. [Apple limits a Live Activity to eight active hours](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities), so use NearMic itself to confirm the current state during long sessions. If a connection starts in the background, reopen NearMic to show the card.

## If something goes wrong

- **Finding your Mac** — Check the Mac menu bar and Local Network permission. Reopen the iPhone app after a long background disconnect. Guest Wi-Fi, a VPN or a firewall can block discovery.
- **Pairing interrupted** — If only one device saved the key, use the device button below the microphone and choose **Forget**. Wait for the Mac to display a new code, then scan again.
- **No input** — Check Audio MIDI Setup for NearMic after the restart. Allow microphone access for the app receiving the sound. Test a recording in QuickTime Player with NearMic selected and verify both mute buttons. Use headphones to avoid acoustic feedback.
- **Removal** — Forget the pairing from either device while both are online. Quit both apps. Move only the NearMic.driver bundle above to the Trash with administrator approval, restart the Mac, then remove the apps.

## Design and limits

- The Mac advertises a separate Bonjour service for each paired device, derived from its own random key. The QR contains a temporary 256-bit secret and the Mac’s ephemeral Curve25519 public key. TLS 1.2 with a pre-shared key and AES-128-GCM protects the handshake. Both sides derive a new shared secret using Curve25519 and HKDF-SHA256. The Mac retires the invitation on pairing. Keychain holds the derived pairing keys, Mac names, and outstanding removal secrets. Anyone able to scan an unused code can attempt to pair first.
- Subsequent TLS-PSK connections reuse the saved key. They do not provide per-session forward secrecy. The connection is local. The receiver trusts the local Mac, where the virtual device is system-wide. Another local process could inject samples through its writable Core Audio property. Use on a trusted Mac.
- A real-time audio sink writes to a preallocated single-producer queue. The sender packetizes 10 ms of 48 kHz mono signed 16-bit PCM at a time, about 768 kbit/s per live Mac before overhead. TCP retransmissions can increase latency on a congested network. The driver uses a bounded PCM queue, a hardware-clock-based timestamp, and lock-free float conversion on the input callback. A 10 ms packet is not an end-to-end latency measurement.
- The tests exercise the actual packaged driver in a test host, synthetic audio at two sample rates, TLS authentication and message framing, and both app state machines over Bonjour using in-memory credentials and simulated audio devices. They do not establish that macOS has loaded the plug-in or that a physical iPhone can stream to a third-party app. Verify those after installation.
