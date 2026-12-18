"""Print the UDID of the CI test simulator: an iPhone 17 on the iOS 26.4 runtime.

Used by .github/workflows/ios.yml on the macOS runners. The runtime must match the selected
Xcode (26.4), so the build and every test shard use the same device type and OS.
"""

import json
import subprocess
import sys

RUNTIME = "iOS-26-4"
NAME = "iPhone 17"

devices = json.loads(
    subprocess.run(
        ["xcrun", "simctl", "list", "devices", "available", "-j"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
)["devices"]
for runtime, items in devices.items():
    if RUNTIME in runtime:
        for device in items:
            if device["name"] == NAME:
                print(device["udid"])
                sys.exit(0)
sys.exit(f"no {NAME} on an {RUNTIME} runtime")
