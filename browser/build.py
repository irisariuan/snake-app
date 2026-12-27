#!/usr/bin/env python3
"""Packs the browser extension.

    python3 browser/build.py          browser/build/chrome, firefox and a .zip of each
    python3 browser/build.py --store  chrome's .zip for the Chrome Web Store
    python3 browser/build.py --version 0.4.0.7   with that version number
    python3 browser/build.py --updates 0.4.0.7 snake.xpi https://…/snake.xpi
                                      Firefox's update file for a signed .xpi

browser/src is the extension as Firefox and Safari take it (the Mac and
iPhone apps carry it, see the Xcode projects). Chrome gets another manifest:
without Firefox's part, with its own kind of background, and with the key that gives it the same id on every
computer: the Snake App allows that id. The store refuses a key in what is
uploaded and has one of its own, which the app allows too (README.md here).
"""

import hashlib
import json
import re
import shutil
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEY = (HERE / "chrome-key.txt").read_text().strip()
# Where Firefox looks for a newer version. Every installed copy has this
# address and no other, so it stays: a release whose one file is replaced.
UPDATES = "https://github.com/irisariuan/snake-app/releases/download/firefox-updates/updates.json"


def updates(version, xpi, address):
    gecko = json.loads((HERE / "src/manifest.json").read_text())["browser_specific_settings"]["gecko"]
    return {"addons": {gecko["id"]: {"updates": [{
        "version": version, "update_link": address,
        "update_hash": "sha256:" + hashlib.sha256(Path(xpi).read_bytes()).hexdigest(),
        "applications": {"gecko": {"strict_min_version": gecko["strict_min_version"]}},
    }]}}}


def main():
    args = sys.argv[1:]
    if args[:1] == ["--updates"]:
        print(json.dumps(updates(*args[1:]), indent=2))
        return
    store = "--store" in args
    version = args[args.index("--version") + 1] if "--version" in args else None
    # Chrome takes no part above 65535, neither takes one that starts with 0.
    if version and not (re.fullmatch(r"(0|[1-9]\d*)(\.(0|[1-9]\d*)){3}", version) and max(map(int, version.split("."))) <= 65535):
        sys.exit("not a version such as 0.4.0.7: " + version)
    build = HERE / "build"
    shutil.rmtree(build, ignore_errors=True)
    for browser in ["chrome"] if store else ["chrome", "firefox"]:
        out = build / browser
        shutil.copytree(HERE / "src", out)
        manifest = json.loads((HERE / "src/manifest.json").read_text())
        manifest["version"] = version or manifest["version"]
        if browser == "chrome":
            del manifest["browser_specific_settings"]
            manifest["background"] = {"service_worker": manifest["background"]["scripts"][0], "type": "module"}
            if not store:
                manifest["key"] = KEY
        else:
            manifest["browser_specific_settings"]["gecko"]["update_url"] = UPDATES
            # Apple's check of iPhone apps wants it, Firefox does not know it.
            del manifest["background"]["persistent"]
        (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        with zipfile.ZipFile(build / f"snake-{browser}-{manifest['version']}.zip", "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(out.rglob("*")):
                if f.is_file():
                    z.write(f, f.relative_to(out))
        print(out)


if __name__ == "__main__":
    main()
