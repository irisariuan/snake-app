#!/bin/sh
# Builds the app for the Simulator and, without signing, for a real
# iPhone (which proves it compiles and links for the device; installing
# on one needs the paid developer account's signature).
#
#   sh scripts/ci-build.sh [all|simulator|device]   (default: all)
#
# CI runs "simulator" and "device" as two jobs side by side.
set -eu
what=${1:-all}
case "$what" in all|simulator|device) ;; *) echo "usage: ci-build.sh [all|simulator|device]" >&2; exit 2;; esac
cd "$(dirname "$0")/.."
xcodebuild -version
if [ -d Kit/Frameworks/Mobile.xcframework ]; then echo "with the routing core"; else echo "without the routing core"; fi
udid=$(sh scripts/simulator.sh)
echo "simulator $udid"
run() {
	echo "== xcodebuild $*"
	# The whole log is long; errors and the result are what matters.
	if ! xcodebuild -project Snake.xcodeproj -scheme Snake -configuration Debug \
		-derivedDataPath build/dd -skipPackagePluginValidation "$@" > build/xcodebuild.log 2>&1; then
		grep -E "error|warning: unre|BUILD|fatal|ld:|Undefined|duplicate" build/xcodebuild.log | head -150
		echo "-- last lines"
		tail -40 build/xcodebuild.log
		exit 1
	fi
	grep -E "warning:" build/xcodebuild.log | sort -u | head -40 || true
	tail -3 build/xcodebuild.log
}
mkdir -p build
if [ "$what" = device ]; then
	run -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
	app=build/dd/Build/Products/Debug-iphoneos/Snake.app
	test -d "$app/PlugIns/SnakeTunnel.appex"
	test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.ariuan.snake
	test "$(plutil -extract CFBundleIdentifier raw "$app/PlugIns/SnakeTunnel.appex/Info.plist")" = com.ariuan.snake.tunnel
	ls -la build/dd/Build/Products/Debug-iphoneos/
	exit 0
fi
run -destination "id=$udid" build
if [ "$what" = all ]; then
	run -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
fi
app=build/dd/Build/Products/Debug-iphonesimulator/Snake.app
test -d "$app/PlugIns/SnakeTunnel.appex"
plutil -p "$app/Info.plist" | grep -E "CFBundleIdentifier|MinimumOSVersion|CFBundleShortVersionString"
plutil -p "$app/PlugIns/SnakeTunnel.appex/Info.plist" | grep -E "CFBundleIdentifier|NSExtension" -A3
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.ariuan.snake
test "$(plutil -extract CFBundleIdentifier raw "$app/PlugIns/SnakeTunnel.appex/Info.plist")" = com.ariuan.snake.tunnel
test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$app/PlugIns/SnakeTunnel.appex/Info.plist")" = com.apple.networkextension.packet-tunnel
# Shortcuts actions: Xcode writes their description into the app at
# build time (Metadata.appintents); without it Shortcuts shows nothing.
ls "$app/Metadata.appintents"
grep -q TurnOnSnake "$app/Metadata.appintents/extract.actionsdata"
echo "App Intents metadata: present"
echo "entitlements of the Simulator build:"
codesign -d --entitlements - "$app" 2>/dev/null | head -20 || true
ls -la build/dd/Build/Products/Debug-iphoneos/ 2>/dev/null || true
