# NearMic

NearMic sends an iPhone’s built-in microphone to a virtual input on a Mac. Both apps are native SwiftUI. One phone can feed multiple Macs simultaneously. Each Mac pairs with one phone. Multiple recording apps can select the same NearMic input on a Mac. No account, server, or audio files are needed.

## Building from source

This repository includes source code and an Xcode project. Build the apps before running the setup script.

Open `NearMic.xcodeproj` in Xcode. Build NearMicMac on macOS 14 or newer. Use the NearMicPhone scheme with a signing team and a physical iPhone running iOS 17 or newer. Select your signing team for both NearMicPhone and NearMicActivity. If a bundle ID is unavailable, choose your own unique phone ID and use that ID with an `.activity` suffix for the extension. QR pairing requires a physical device. The generated Xcode project is included. If adding files, edit project.yml and run `xcodegen generate`.

To use the setup script, build from the repository root with your Apple development team ID and provisioning profiles available locally.

```sh
Scripts/test.sh
DEVELOPMENT_TEAM=YOUR_TEAM_ID Scripts/build.sh
```

Without `DEVELOPMENT_TEAM`, the script still compiles the phone target but omits signing. The Mac target builds its own driver package, so no third-party audio software is required. These are local development builds. The Mac app and driver are ad hoc signed, the installer is unsigned, and neither is notarized. The iPhone build is usable on provisioned devices until its developer signing credentials or profile expire.

## First use on this Mac

1. After a signed command-line build, connect and unlock the paired iPhone. In Finder, double-click **Set Up NearMic.command** in the project folder. This installs the development build on the matching phone, copies the Mac app to your Applications folder, and opens it. The script needs Xcode and a signed phone build. Running it with `--check` only verifies eligibility. If you ran both apps directly from Xcode, skip this step.
2. Click **Install input** in NearMic. Approve the macOS installer, restart the Mac, then reopen NearMic. This installs a system-wide Core Audio plug-in in `/Library/Audio/Plug-Ins/HAL/NearMic.driver`. The installer does not restart the audio service during a call.
3. Allow Local Network on both devices. Open NearMic on the phone, allow Camera, scan the Mac’s QR code in NearMic and grant Microphone access. Keep the code private. Both devices should be nearby with Wi-Fi enabled. A shared Wi-Fi network that allows Bonjour is the easiest setup.
4. In the calling or recording app, select **NearMic** as the microphone. Reopen that app if its list predates installation. The app does not change your preferred input. macOS may select NearMic automatically if it is the only available input.

## Using several Macs

- For each additional Mac, install and open the Mac app and its input. In NearMic on the iPhone tap the device button below the microphone, then **Add Mac**, and scan that Mac’s code. The first pairing stays active during setup. Existing 1.0 keys are recognized on upgrade. Use version 1.1 or later on both sides for multi-Mac pairing and removal.
- Leave NearMic running in each Mac’s menu bar. Optionally enable **Open at Login**. Opening the iPhone app reconnects to all available paired Macs. Tap the device button below the microphone on the phone for individual names and status.
- The phone mutes all Macs. A Mac’s mute affects only its own input. Mutes persist. A live session can keep streaming while the phone is locked. The iOS audio session stays active for immediate unmute, so the orange microphone indicator may remain visible. Quit the phone app to stop capture completely.
- To remove just one Mac, tap the device button on the phone and choose **Forget** next to the Mac. Alternatively choose **Forget iPhone** on that Mac. Audio to that Mac stops immediately. Both apps remove the pairing once they can reach each other. Other Macs keep receiving audio. A dropped connection alone never erases a pairing.
- If a device was offline when forgotten, open both apps on the same local network to complete removal. The initiating device deletes the audio key and retains only a deletion-specific secret until the other side acknowledges. This secret cannot authenticate an audio stream.

## Controls and Live Activity

- Tap the device button below the microphone on either device to pick Glacier, Iris, Ember, Graphite or Pearl. Each device remembers its color. On the Mac this panel also contains **Open at Login**.
- On iPhone, **Haptic Feedback** is on by default. Turn on **Mute & Unmute Sounds** for a falling tone on mute and a rising tone on unmute. NearMic briefly holds back audio while a cue plays. **App Permissions** opens iOS Settings.
- Starting with iPhone version 1.3, **Live Activity** is on by default. Open NearMic and wait for a connection before locking the phone. Allow Live Activities if iOS asks. The Lock Screen and Dynamic Island show the current session. The card shows the number of Macs receiving audio when live and the connected count when paused or muted. It contains no Mac names or audio. Mute and Unmute affect all Macs and require device authentication.
- The card follows interruptions and ends when the last Mac disconnects. Turning off **Live Activity** or dismissing the card leaves the audio session unchanged. Locking the phone permits background audio. Powering it off stops capture. [Apple limits a Live Activity to eight active hours](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities), so use NearMic itself to confirm the current state during long sessions. If a connection starts in the background, reopen NearMic to show the card.

## If something goes wrong

- **Finding your Mac** — Check the Mac menu bar and Local Network permission. Reopen the iPhone app after a long background disconnect. Guest Wi-Fi, a VPN or a firewall can block discovery.
- **Pairing interrupted** — If only one device saved the key, use the device button below the microphone and choose **Forget**. Wait for the Mac to display a new code, then scan again.
- **No input** — Check Audio MIDI Setup for NearMic after the restart. Allow microphone access for the app receiving the sound. Test a recording in QuickTime Player with NearMic selected and verify both mute buttons. Use headphones to avoid acoustic feedback.
- **Removal** — Forget the pairing from either device while both are online. Quit both apps. Move only the NearMic.driver bundle above to the Trash with administrator approval, restart the Mac, then remove the apps.

## Design and limits

- The Mac advertises a random-key-derived Bonjour service. The QR contains a temporary 256-bit secret and the Mac’s ephemeral Curve25519 public key. TLS 1.2 with a pre-shared key and AES-128-GCM protects the handshake. Both sides derive a new shared secret using Curve25519 and HKDF-SHA256. The Mac retires the invitation on pairing. Keychain holds the derived pairing keys, Mac names, and outstanding removal secrets. Anyone able to scan an unused code can attempt to pair first.
- Subsequent TLS-PSK connections reuse the saved key. They do not provide per-session forward secrecy. The connection is local. The receiver trusts the local Mac, where the virtual device is system-wide. Another local process could inject samples through its writable Core Audio property. Use on a trusted Mac.
- A real-time audio sink writes to a preallocated single-producer queue. The sender packetizes 10 ms of 48 kHz mono signed 16-bit PCM at a time, about 768 kbit/s per live Mac before overhead. TCP retransmissions can increase latency on a congested network. The driver uses a bounded PCM queue, a hardware-clock-based timestamp, and lock-free float conversion on the input callback. A 10 ms packet is not an end-to-end latency measurement.
- The tests exercise the actual packaged driver in a test host, synthetic audio at two sample rates, TLS authentication and message framing, and both app state machines over Bonjour using in-memory credentials and simulated audio devices. They do not establish that macOS has loaded the plug-in or that a physical iPhone can stream to a third-party app. Verify those after installation.
