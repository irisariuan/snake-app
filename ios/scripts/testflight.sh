#!/bin/sh
# Builds Snake for the App Store Connect upload and sends it to
# TestFlight.
#
#   TEAM=ABCDE12345 sh scripts/testflight.sh archive   build and sign only
#   TEAM=ABCDE12345 sh scripts/testflight.sh upload    send that build
#
# Needs: Xcode 27 or later (older ones refuse the icon file) with the
# paid account added (Settings > Accounts; its team must not be a
# "Personal Team"), an iPhone registered with that team if Xcode says it
# has no devices (connect it and run Snake on it once), the routing core (scripts/build-core.sh), and for "upload" an app record
# for com.ariuan.snake in App Store Connect. Xcode registers the ids,
# the app group and the signing files in the account by itself
# (-allowProvisioningUpdates).
#
# Builds are marked "TestFlight Internal Only": they go to people in the
# App Store Connect team and cannot be sent to outside testers or the
# App Store. INTERNAL=false makes a build without that mark (Apple
# reviews it, and guideline 5.4 wants VPN apps from an organization).
set -eu
what=${1:-}
case "$what" in archive|upload) ;; *) echo "usage: TEAM=<team id> testflight.sh archive|upload" >&2; exit 2;; esac
: "${TEAM:?set TEAM to the 10-character team id (developer.apple.com/account, Membership details)}"
internal=${INTERNAL:-true}
case "$internal" in true|false) ;; *) echo "INTERNAL must be true or false" >&2; exit 2;; esac
cd "$(dirname "$0")/.."
archive=build/Snake.xcarchive
mkdir -p build
# Runs a command with its (long) output in a log; shows what matters.
logged() {
	log=$1
	shift
	if ! "$@" > "$log" 2>&1; then
		grep -E "error|ERROR|FAILED" "$log" | sort -u | head -60 >&2 || true
		echo "failed; the whole log is $PWD/$log" >&2
		exit 1
	fi
}
if [ "$what" = archive ]; then
	sh scripts/check-intents.sh
	# Without the core the app builds but routes nothing.
	if [ ! -d Kit/Frameworks/Mobile.xcframework ]; then
		echo "the routing core is missing: run  sh scripts/build-core.sh ../../snake-core" >&2
		exit 1
	fi
	rm -rf "$archive"
	logged build/archive.log xcodebuild -project Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "generic/platform=iOS" -archivePath "$archive" -derivedDataPath build/dd-release \
		-skipPackagePluginValidation -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" archive
	echo "archived: $PWD/$archive"
	exit 0
fi
[ -d "$archive" ] || { echo "no archive: run  testflight.sh archive  first" >&2; exit 1; }
# manageAppVersionAndBuildNumber: Xcode picks the next free build number.
cat > build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$TEAM</string>
	<key>manageAppVersionAndBuildNumber</key>
	<true/>
	<key>testFlightInternalTestingOnly</key>
	<$internal/>
</dict>
</plist>
PLIST
rm -rf build/export
logged build/upload.log xcodebuild -exportArchive -archivePath "$archive" -exportPath build/export \
	-exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates
tail -3 build/upload.log
echo "uploaded; App Store Connect > Snake > TestFlight shows it once Apple has processed it"
