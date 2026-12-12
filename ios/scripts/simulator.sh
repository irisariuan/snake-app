#!/bin/sh
# Prints the id of an available iPhone simulator (the newest system,
# the first iPhone listed there).
set -eu
xcrun simctl list devices available -j | python3 -c '
import json, sys
devs = json.load(sys.stdin)["devices"]
best = None
for runtime in sorted(devs):
    if "iOS" not in runtime:
        continue
    for d in devs[runtime]:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            best = d["udid"]
            break
if not best:
    sys.exit("no iPhone simulator is installed")
print(best)
'
