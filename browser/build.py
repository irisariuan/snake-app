#!/usr/bin/env python3
"""Packs the browser extension.

    python3 browser/build.py          browser/build/chrome, firefox and a .zip of each
    python3 browser/build.py --store  chrome's .zip for the Chrome Web Store

browser/src is the extension as Firefox and Safari take it (the Mac and
iPhone apps carry it, see the Xcode projects). Chrome gets another manifest:
without Firefox's part, with its own kind of background, and with the key that gives it the same id on every
computer: the Snake App allows that id. The store refuses a key in what is
uploaded and has one of its own (README.md here).
"""

import json
import shutil
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEY = (HERE / "chrome-key.txt").read_text().strip()


def main():
    store = "--store" in sys.argv[1:]
    build = HERE / "build"
    shutil.rmtree(build, ignore_errors=True)
    for browser in ["chrome"] if store else ["chrome", "firefox"]:
        out = build / browser
        shutil.copytree(HERE / "src", out)
        manifest = json.loads((HERE / "src/manifest.json").read_text())
        if browser == "chrome":
            del manifest["browser_specific_settings"]
            manifest["background"] = {"service_worker": manifest["background"]["scripts"][0], "type": "module"}
            if not store:
                manifest["key"] = KEY
        (out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        with zipfile.ZipFile(build / f"snake-{browser}-{manifest['version']}.zip", "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(out.rglob("*")):
                if f.is_file():
                    z.write(f, f.relative_to(out))
        print(out)


if __name__ == "__main__":
    main()
