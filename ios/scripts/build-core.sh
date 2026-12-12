#!/bin/sh
# Builds the routing core for the iPhone app and puts it where the
# Xcode project looks for it (Kit/Frameworks/Mobile.xcframework).
#
#   sh scripts/build-core.sh [path to snake-core]
#
# The core is the private snake-core repository; by default it is
# expected next to snake-app. Needs Xcode and Go. Without the core the
# app still builds and its screens work, but it cannot route.
set -eu
cd "$(dirname "$0")/.."
core=${1:-../../snake-core}
if [ ! -f "$core/scripts/build-ios-core.sh" ]; then
	echo "snake-core not found at $core: give its path" >&2
	exit 1
fi
mkdir -p Kit/Frameworks
sh "$core/scripts/build-ios-core.sh" "$PWD/Kit/Frameworks"
echo "Open Snake.xcodeproj (or File > Packages > Reset Package Caches if it was open)."
