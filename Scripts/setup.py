"""Local Xcode setup. All provisioning and authentication stay with Apple tools."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import plistlib
import re
import ssl
import subprocess
import sys
import tempfile

BASE = "app.nearmic.phone"
BUILD = Path.cwd() / "build" / "Setup"
CONNECT = ("Connect your unlocked iPhone or iPad by cable and tap Trust. Open Xcode → Window → "
           "Devices and Simulators, wait for pairing to finish, then run setup again.")


def choose(items, label, describe):
    if len(items) == 1:
        return items[0]
    print("Choose your " + label)
    for i, item in enumerate(items, 1):
        print(f"  {i}. {describe(item)}")
    while True:
        number = input("Enter a number or press Return to cancel: ").strip()
        if not number:
            sys.exit("Setup cancelled.")
        if number.isdecimal() and 1 <= int(number) <= len(items):
            return items[int(number) - 1]


def signing_team():
    override = os.environ.get("DEVELOPMENT_TEAM")
    if override:
        if not re.fullmatch("[A-Z0-9]{10}", override):
            sys.exit("Check your DEVELOPMENT_TEAM value. Apple team IDs contain 10 letters or digits.")
        return override
    # Xcode's team cache is optional. Read only the list of teams.
    prefs = Path.home() / "Library/Preferences/com.apple.dt.Xcode.plist"
    data = subprocess.run(["plutil", "-extract", "IDEProvisioningTeamByIdentifier",
                           "xml1", "-o", "-", str(prefs)], capture_output=True)
    teams = {}
    if data.returncode == 0:
        for group in plistlib.loads(data.stdout).values():
            for item in group:
                if not isinstance(item, dict):
                    continue
                key = item.get("teamID", "")
                if re.fullmatch("[A-Z0-9]{10}", key):
                    teams[key] = item.get("teamName", key) + " (" + item.get("teamType", key) + ")"
    if not teams:
        sys.exit("In Xcode → Settings → Accounts, sign in and select your team. Then run setup again.\n"
                 "If the team isn't detected, follow the manual Xcode steps in docs/guide.md.")
    return choose(list(teams), "Apple team", teams.get)


def device_info(*args):
    with tempfile.TemporaryDirectory() as temp:
        output = Path(temp) / "result.json"
        result = subprocess.run(["xcrun", "devicectl", *args, "--timeout", "20",
                                 "--json-output", str(output)], capture_output=True)
        if result.returncode:
            sys.exit(CONNECT)
        return json.loads(output.read_text())["result"]


def connected_phones(devices):
    phones = []
    for device in devices:
        hw = device["hardwareProperties"]
        conn = device["connectionProperties"]
        if (hw.get("deviceType") in ("iPhone", "iPad") and hw.get("reality") == "physical"
                and conn.get("pairingState") == "paired"
                and (conn.get("transportType") == "wired" or conn.get("tunnelState") == "connected")):
            phones.append(device)
    return phones


def phone_id(device, team):
    # Retain the identifier on the original developer installs. New users get
    # stable, team-specific IDs for both the app and its Live Activity.
    unique = BASE + "." + team.lower()
    for name in [unique, BASE]:
        info = device_info("device", "info", "apps", "--device", device, "--bundle-id", name)
        if any(app["bundleIdentifier"] == name for app in info["apps"]):
            return name
    return unique


def build(scheme, destination, *options):
    print("Building " + ("the iPhone and iPad app and Live Activity…" if scheme == "NearMicPhone" else "the Mac app…"))
    BUILD.mkdir(parents=True, exist_ok=True)
    logfile = BUILD / (scheme + ".log")
    with logfile.open("w") as log:
        result = subprocess.run(["xcodebuild", "-project", "NearMic.xcodeproj", "-scheme", scheme,
                                 "-configuration", "Release", "-derivedDataPath", str(BUILD),
                                 "-destination", destination, *options, "build"],
                                stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        errors = [line for line in logfile.read_text(errors="replace").splitlines() if "error:" in line]
        print("\n".join(errors[:4]))
        sys.exit(f"Build failed. Check Xcode's Accounts and iOS support. See {logfile}")
    platform = "Release-iphoneos" if scheme == "NearMicPhone" else "Release"
    app = BUILD / "Build/Products" / platform / "NearMic.app"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    return app


def signing_dates(bundle):
    # Inspect the leaf that actually signed this executable. A provisioning
    # profile can include other developers' certificates with different dates.
    profile = subprocess.check_output(
        ["/usr/bin/security", "cms", "-D", "-i", bundle / "embedded.mobileprovision"],
        stderr=subprocess.DEVNULL)
    expires = plistlib.loads(profile)["ExpirationDate"].replace(tzinfo=timezone.utc)
    with tempfile.TemporaryDirectory() as temp:
        prefix = str(Path(temp) / "cert")
        subprocess.run(["/usr/bin/codesign", "-d", "--extract-certificates=" + prefix, bundle],
                       check=True, stderr=subprocess.DEVNULL)
        end = subprocess.check_output(
            ["/usr/bin/openssl", "x509", "-inform", "der", "-in", prefix + "0", "-noout", "-enddate"],
            text=True, stderr=subprocess.DEVNULL).strip()
    cert_time = ssl.cert_time_to_seconds(end.removeprefix("notAfter="))
    return expires, datetime.fromtimestamp(cert_time, timezone.utc)


def renewal_note(app):
    try:
        bundles = [app, *(app / "PlugIns").glob("*.appex")]
        dates = [signing_dates(bundle) for bundle in bundles]
        profile = min(pair[0] for pair in dates).astimezone()
        cert = min(pair[1] for pair in dates).astimezone()
        return (f"Mobile profile expires {profile:%Y-%m-%d %H:%M %Z}. "
                f"Signing certificate expires {cert:%Y-%m-%d %H:%M %Z}.\n"
                "Run this setup again before the earlier date using the same Apple team.")
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.CalledProcessError):
        # An optional date check must never turn a successful install into an error.
        return ("Signing dates unavailable. Free Personal Team profiles normally last seven days. "
                "Run this setup again with the same Apple team to renew.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="check prerequisites without building or installing")
    options = parser.parse_args()
    team = signing_team()
    print("Looking for a paired iPhone or iPad…")
    phones = connected_phones(device_info("list", "devices")["devices"])
    if not phones:
        sys.exit(CONNECT)
    phone = choose(phones, "iPhone or iPad", lambda d: d["deviceProperties"]["name"])
    props = phone["deviceProperties"]
    if int(props["osVersionNumber"].split(".")[0]) < 17:
        sys.exit("NearMic needs iOS 17 or later.")
    if props.get("developerModeStatus") == "disabled":
        sys.exit("On your iPhone or iPad, enable Settings → Privacy & Security → Developer Mode. "
                 "Restart and confirm, then run setup again.")
    device = phone["identifier"]
    bundle = phone_id(device, team)
    desktop = Path.home() / "Applications/NearMic.app"
    if Path("/Applications/NearMic.app").exists():
        desktop = Path("/Applications/NearMic.app")
    if desktop.exists():
        info = plistlib.loads((desktop / "Contents/Info.plist").read_bytes())
        if info.get("CFBundleIdentifier") != "app.nearmic.desktop":
            sys.exit(f"Another app is already at {desktop}. Move it aside first.")
    print("Device:", props["name"], "• Xcode team:", team)
    print("Mac:", "Keep existing NearMic" if desktop.exists() else "Install in ~/Applications")
    if options.check:
        print("Ready. No changes made.")
        return
    print("Xcode will sign NearMic using this team and register the device if needed.")
    if input("Press Return to install, or type q to cancel: ").strip():
        sys.exit("Setup cancelled.")
    app = build("NearMicPhone", "platform=iOS,id=" + phone["hardwareProperties"]["udid"],
                "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration",
                "DEVELOPMENT_TEAM=" + team, "NEARMIC_PHONE_ID=" + bundle)
    mac = None if desktop.exists() else build("NearMicMac", "platform=macOS,arch=" + os.uname().machine)
    print("Installing NearMic. Keep your device unlocked…")
    result = subprocess.run(["xcrun", "devicectl", "device", "install", "app",
                             "--device", device, app, "--timeout", "90"], stdout=subprocess.DEVNULL)
    if result.returncode:
        sys.exit("Couldn't install on the device. " + CONNECT)
    if mac:
        desktop.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=desktop.parent) as folder:
            staging = Path(folder) / "NearMic.app"
            subprocess.run(["ditto", mac, staging], check=True)
            staging.rename(desktop)
    subprocess.run(["open", desktop], check=True)
    print("Installed! If NearMic asks, choose Install input and restart your Mac once.")
    print("Open NearMic on your iPhone or iPad. Scan the Mac's QR code the first time.")
    print(renewal_note(app))


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        sys.exit("\nSetup cancelled.")
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"Setup stopped. {error}\nSee docs/guide.md for manual setup.")
