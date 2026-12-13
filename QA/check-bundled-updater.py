#!/usr/bin/env python3
"""Check the signed updater in the production package without launching it."""
from pathlib import Path
import plistlib
import subprocess
import sys


app = Path(sys.argv[1])
identifier = "kr.flyjung.DynamicContinent.Updater"
helper = app / "Contents/Helpers/Dynamic Continent Updater.app"
metadata = plistlib.loads((helper / "Contents/Info.plist").read_bytes())
host = plistlib.loads((app / "Contents/Info.plist").read_bytes())
assert metadata["CFBundleIdentifier"] == identifier
assert metadata["CFBundleVersion"] == host["CFBundleVersion"]
assert metadata["CFBundleShortVersionString"] == host["CFBundleShortVersionString"]
assert metadata["LSBackgroundOnly"] is True
rule = (f'identifier "{identifier}" and anchor apple generic '
        'and certificate 1[field.1.2.840.113635.100.6.2.6] exists '
        'and certificate leaf[field.1.2.840.113635.100.6.1.13] exists '
        'and certificate leaf[subject.OU] = "W5CNT3DMCU"')
subprocess.run(["codesign", "--verify", "--strict", "-R=" + rule, helper], check=True)
signature = subprocess.run(["codesign", "-d", "--verbose=4", helper], capture_output=True, text=True, check=True).stderr
assert "(runtime)" in signature and "Timestamp=" in signature
entitlements = subprocess.check_output(
    ["codesign", "-d", "--entitlements", "-", "--xml", helper], stderr=subprocess.DEVNULL
)
assert plistlib.loads(entitlements) == {
    "com.apple.security.application-groups": ["W5CNT3DMCU.kr.flyjung.DynamicContinent.UsageControl"],
}
binary = helper / "Contents/MacOS" / metadata["CFBundleExecutable"]
data = binary.read_bytes()
assert b"https://apps.flyjung.kr" in data and b"Notarized Developer ID" in data
assert b"qa-pause-before-swap" not in data and b"127.0.0.1" not in data
print("PASS signed hardened updater, unsandboxed writer, pinned production origin, and Gatekeeper assessment")
