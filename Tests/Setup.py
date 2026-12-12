"""Check selection and signing without changing any developer account or device."""
from datetime import datetime, timezone
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from Scripts import setup


def phone(kind="iPhone", reality="physical", pairing="paired", transport="wired", tunnel="disconnected"):
    return {"hardwareProperties": {"deviceType": kind, "reality": reality},
            "connectionProperties": {"pairingState": pairing, "transportType": transport, "tunnelState": tunnel}}


wired = phone()
ipad = phone(kind="iPad")
offline = phone(kind="iPad", transport=None, tunnel="unavailable")
del offline["hardwareProperties"]["reality"]
wifi = phone(transport="localNetwork", tunnel="connected")
assert setup.connected_phones([phone(kind="Apple Watch"), phone(reality="simulated"),
                               phone(pairing="unpaired"), phone(transport="localNetwork"),
                               offline, wired, wifi, ipad]) == [wired, wifi, ipad]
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
print("PASS  eligible iPhones and iPads, team choice, new installs and original pairing identity")

with tempfile.TemporaryDirectory() as folder:
    app = Path(folder) / "NearMic.app"
    (app / "PlugIns/NearMicActivity.appex").mkdir(parents=True)
    early, middle, late = [datetime(2030, month, 15, 12, tzinfo=timezone.utc) for month in (2, 5, 9)]
    with patch("Scripts.setup.signing_dates", side_effect=[(late, middle), (early, late)]):
        note = setup.renewal_note(app)
        assert "2030-02" in note and "2030-05" in note and "2030-09" not in note
    with patch("Scripts.setup.signing_dates", side_effect=OSError()):
        assert "unavailable" in setup.renewal_note(app)
print("PASS  earliest app and extension signing dates and missing profile fallback")
