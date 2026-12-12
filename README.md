# NearMic

Use your iPhone or iPad as a wireless microphone for one or more Macs. Scan a QR code once per pairing, then open NearMic to reconnect over Wi-Fi. Each Mac can [switch between devices](docs/guide.md#switching-microphones) and receives one encrypted audio stream at a time. No NearMic account required.

<p align="center">
  <a href="https://saphitv.github.io/nearmic/"><img src="docs/images/demo.jpg" width="46.4%" alt="Watch the NearMic demo in 1080p"></a>
  <img src="docs/images/iphone.jpg" width="12%" alt="NearMic on iPhone with two Macs connected">
  <img src="docs/images/mac.jpg" width="24.8%" alt="NearMic on Mac with a microphone level ring and Mute button">
  <img src="docs/images/lock-screen.png" width="12%" alt="iPhone Lock Screen showing the NearMic Live Activity and Mute button">
</p>
<p align="center"><a href="https://saphitv.github.io/nearmic/"><strong>▶ Watch the demo</strong> · 22 seconds · 1080p</a></p>

## Install

You’ll need macOS 14+ and iOS or iPadOS 17+. No paid Apple membership required. For iPad support and microphone switching, use version 1.4 or newer on both sides.

1. **Mac** — [Download the installer](https://github.com/saphitv/nearmic/releases/latest/download/NearMic-Mac.pkg). It installs the app and microphone together. [Read this if macOS blocks it](docs/guide.md#mac). Restart once, then open NearMic.
2. **iPhone or iPad** — [Download the IPA](https://github.com/saphitv/nearmic/releases/latest/download/NearMic-iPhone.ipa) and open it with [AltStore Classic](docs/guide.md#iphone). Free signing lasts seven days. [AltStore can refresh it automatically](docs/guide.md#renewal). Prefer Apple’s tools? [Use the Xcode setup instead](docs/guide.md#xcode-setup).
3. **Pair** — On the same Wi-Fi, scan the Mac’s QR code in NearMic on your iPhone or iPad. Choose **NearMic** as your microphone in any Mac app.

### Ask your agent

Copy this into a coding agent on your Mac with your iPhone connected.

```text
Install NearMic from https://github.com/saphitv/nearmic on my Mac and iPhone.
Review docs/guide.md and the setup scripts. Build from source with Xcode
using Set Up NearMic.command. Keep existing pairings and security settings.
Guide me through approvals and pairing, then tell me when to renew.
```

[Setup and troubleshooting](docs/guide.md) · [Using several Macs](docs/guide.md#using-several-macs) · [Privacy and limits](docs/guide.md#design-and-limits)

---

*Made with AI. Codex structured the project and wrote most of the code under human direction.*
