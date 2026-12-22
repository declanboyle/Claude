#!/usr/bin/env python3
"""Prints test screenshots into the CI log as small base64 JPEGs, for reviewers who can read logs but not artifacts."""
import base64, json, subprocess, sys
from pathlib import Path

folder, label = Path(sys.argv[1]), sys.argv[2]
for test in json.loads((folder / "manifest.json").read_text()):
    for a in test["attachments"]:
        source = folder / a["exportedFileName"]
        if source.suffix.lower() not in (".png", ".jpg", ".jpeg", ".heic"):
            continue
        small = Path("/tmp/small.jpg")
        subprocess.run(["sips", "-Z", "1100", "-s", "format", "jpeg", "-s", "formatOptions", "55", str(source), "--out", str(small)], capture_output=True, check=True)
        if a["suggestedHumanReadableName"].startswith("Screenshot"):
            continue  # XCTest's own, one for every step
        name = a["suggestedHumanReadableName"].split("_")[0]
        data = base64.b64encode(small.read_bytes()).decode()
        for n, start in enumerate(range(0, len(data), 4000)):
            print(f"PICTURE|{label}|{name}|{n}|{data[start:start + 4000]}")
