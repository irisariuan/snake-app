#!/bin/sh
# The version number of the four apps. It is in the file VERSION, and here
# goes into every place that needs it written out:
#   sh scripts/version.sh 0.4.0   a new number
#   sh scripts/version.sh         only checks that all places have it
#
# A release with something new gets a new number. One that only fixes bugs
# keeps it: the release workflows give every build a new build number.
set -eu
cd "$(dirname "$0")/.."
if [ $# -gt 0 ]; then
	echo "$1" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || { echo "not a version such as 0.4.0: $1" >&2; exit 1; }
	echo "$1" > VERSION
fi
python3 - "$#" <<'EOF'
import re, sys
write, version = sys.argv[1] != "0", open("VERSION").read().strip()
plist = r"(<key>CFBundleShortVersionString</key>\s*<string>)([0-9.]+)(</string>)"
xcode = r"(MARKETING_VERSION = )([0-9.]+)(;)"
places = {
    "mac/Support/Info.plist": (plist, 1),
    "mac/Support/Widgets-Info.plist": (plist, 1),
    "mac/Support/Safari-Info.plist": (plist, 1),
    "mac/Xcode/Snake.xcodeproj/project.pbxproj": (xcode, 2),
    "ios/Snake.xcodeproj/project.pbxproj": (xcode, 2),
    "android/app/build.gradle.kts": (r'(versionName = ")([0-9.]+)(")', 1),
    "windows/Snake/Snake.csproj": (r"(<Version>)([0-9.]+)(</Version>)", 1),
}
wrong = False
for path, (pattern, count) in places.items():
    with open(path, encoding="utf-8", newline="") as f:
        text = f.read()
    found = [m[1] for m in re.findall(pattern, text)]
    if len(found) != count:
        sys.exit(f"{path}: {len(found)} version numbers, not {count}")
    if write:
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(re.sub(pattern, lambda m: m[1] + version + m[3], text))
    elif set(found) != {version}:
        print(f"{path} has {', '.join(sorted(set(found)))}, VERSION has {version}", file=sys.stderr)
        wrong = True
if wrong:
    sys.exit("run: sh scripts/version.sh " + version)
print("version " + version)
EOF
