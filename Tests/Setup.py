"""Check selection and signing without changing any developer account or device."""
import sys
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from Scripts import setup


def phone(kind="iPhone", reality="physical", pairing="paired", transport="wired", tunnel="disconnected"):
    return {"hardwareProperties": {"deviceType": kind, "reality": reality},
            "connectionProperties": {"pairingState": pairing, "transportType": transport, "tunnelState": tunnel}}


wired = phone()
wifi = phone(transport="localNetwork", tunnel="connected")
assert setup.connected_phones([phone(kind="Apple Watch"), phone(reality="simulated"),
                               phone(pairing="unpaired"), phone(transport="localNetwork"),
                               wired, wifi]) == [wired, wifi]
with patch("builtins.input", side_effect=["3", "2"]):
    assert setup.choose(["A", "B"], "test team", str) == "B"
with patch("Scripts.setup.device_info") as info:
    info.return_value = {"apps": []}
    unique = setup.phone_id("test", "ABCDEFGHIJ")
    assert unique == "app.nearmic.phone.abcdefghij"
    info.return_value = {"apps": [{"bundleIdentifier": unique}]}
    assert setup.phone_id("test", "ABCDEFGHIJ") == unique
    info.side_effect = [{"apps": []}, {"apps": [{"bundleIdentifier": setup.BASE}]}]
    assert setup.phone_id("test", "ABCDEFGHIJ") == setup.BASE
print("PASS  eligible iPhones, team choice, new installs and original pairing identity")
