#!/bin/sh
# Builds Snake.app from the Swift package (no Xcode project needed).
#
#   sh scripts/bundle.sh [output folder]
#
# SNAKED=/path/to/snaked puts the routing helper inside the app, so the
# Helper page can install it. Without it the app still runs, and shows
# sample data when started with SNAKE_DEMO=1.
#
# The app is signed ad hoc ("-"): it runs on the Mac that built it. A
# copy downloaded from elsewhere is stopped by Gatekeeper, which needs
# a Developer ID signature from the paid Apple developer program.
set -eu
cd "$(dirname "$0")/.."
out=${1:-build}
swift build -c release
bin=$(swift build -c release --show-bin-path)
app="$out/Snake.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Snake" "$app/Contents/MacOS/Snake"
cp Support/Info.plist "$app/Contents/Info.plist"
if [ -n "${SNAKED:-}" ]; then
	cp "$SNAKED" "$app/Contents/Resources/snaked"
	chmod 755 "$app/Contents/Resources/snaked"
fi
codesign --force --deep --sign - "$app"
echo "$app"
