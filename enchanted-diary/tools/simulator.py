#!/usr/bin/env python3
"""Prints the ID of the named simulator on the newest installed iOS, creating the simulator if need be."""
import json, subprocess, sys

def simctl(*args):
    return subprocess.run(["xcrun", "simctl", *args], capture_output=True, check=True, text=True).stdout

name = sys.argv[1]
state = json.loads(simctl("list", "-j"))
kind = next(d["identifier"] for d in state["devicetypes"] if d["name"] == name)
runtimes = [r for r in state["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"
            and any(d["identifier"] == kind for d in r["supportedDeviceTypes"])]
runtimes.sort(key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True)
print(name, "on iOS", runtimes[0]["version"], file=sys.stderr)
for runtime in runtimes:
    for device in state["devices"].get(runtime["identifier"], []):
        if device["name"] == name and device["isAvailable"]:
            sys.exit(print(device["udid"]))
print(simctl("create", name, kind, runtimes[0]["identifier"]).strip())
