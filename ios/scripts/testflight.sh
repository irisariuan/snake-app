#!/bin/sh
# Builds Snake for the App Store Connect upload and sends it to
# TestFlight.
#
#   TEAM=ABCDE12345 sh scripts/testflight.sh archive   build and sign only
#   TEAM=ABCDE12345 sh scripts/testflight.sh upload    send that build
#   sh scripts/testflight.sh archive-adhoc             build without an account
#
# "archive-adhoc" is for a machine without the account
# (.github/workflows/testflight.yml): the app is signed with no identity,
# only so that it carries its entitlements, and "upload" gives it the real
# signature. There "upload" signs in with an App Store Connect API key:
# ASC_KEY_PATH (the .p8 file), ASC_KEY_ID and ASC_ISSUER_ID. SEND=false
# then stops after signing.
#
# Needs: Xcode 27 or later (older ones refuse the icon file) with the
# paid account added (Settings > Accounts; its team must not be a
# "Personal Team"), an iPhone registered with that team if Xcode says it
# has no devices (connect it and run Snake on it once), the routing core (scripts/build-core.sh), and for "upload" an app record
# for com.ariuan.snake in App Store Connect. Xcode registers the ids,
# the app group and the signing files in the account by itself
# (-allowProvisioningUpdates).
#
# Policies through iCloud (mac/Sources/SnakeKit/Sync/ICloud.swift) need,
# once per account: the container iCloud.com.ariuan.snake and Push
# Notifications on the app's id, and in the CloudKit Console the record
# type "Policies" with the field "data" of the type Encrypted Bytes,
# deployed to Production. An app that uses Production cannot make them.
#
# Builds are marked "TestFlight Internal Only": they go to people in the
# App Store Connect team and cannot be sent to outside testers or the
# App Store. INTERNAL=false makes a build without that mark (Apple
# reviews it, and guideline 5.4 wants VPN apps from an organization).
set -eu
what=${1:-}
case "$what" in archive|archive-adhoc|upload) ;; *) echo "usage: TEAM=<team id> testflight.sh archive|archive-adhoc|upload" >&2; exit 2;; esac
[ "$what" = archive-adhoc ] || : "${TEAM:?set TEAM to the 10-character team id (developer.apple.com/account, Membership details)}"
internal=${INTERNAL:-true}
case "$internal" in true|false) ;; *) echo "INTERNAL must be true or false" >&2; exit 2;; esac
cd "$(dirname "$0")/.."
archive=build/Snake.xcarchive
mkdir -p build
# Runs a command with its (long) output in a log; shows what matters.
# With the API key it runs on GitHub, where anyone can read the output and
# Xcode's messages name the account, the team and its certificates: there
# only the phrases listed here and Apple's error codes are shown.
logged() {
	log=$1
	shift
	if ! "$@" > "$log" 2>&1; then
		if [ -n "${ASC_KEY_PATH:-}" ]; then
			echo "failed; Xcode's messages, without names:" >&2
			known=$(grep -oE "$phrases" "$log" | sort -u)
			echo "${known:-none of the known ones}" >&2
			# What Apple says about the app's own contents. A sentence that
			# could name an account, a person or a certificate is left out.
			grep -oE "$refusals" "$log" | grep -viE "$private" | cut -c1-400 | sort -u | head -20 >&2 || true
			exit 1
		fi
		grep -E "error|ERROR|FAILED" "$log" | sort -u | head -60 >&2 || true
		echo "failed; the whole log is $PWD/$log" >&2
		exit 1
	fi
}
# Stops unless the app and its extensions ($1 = Snake.app) are signed with what
# the VPN needs; without it the build installs but cannot start its VPN.
entitled() {
	for f in "$1" "$1/PlugIns/SnakeTunnel.appex"; do
		ent=$(codesign -d --entitlements - --xml "$f" 2>/dev/null) || ent=
		for want in packet-tunnel-provider group.com.ariuan.snake; do
			case "$ent" in *"$want"*) ;; *) echo "$f lacks the entitlement $want" >&2; exit 1;; esac
		done
	done
	# Without its entitlement CloudKit ends the app.
	ent=$(codesign -d --entitlements - --xml "$1" 2>/dev/null) || ent=
	for want in iCloud.com.ariuan.snake CloudKit Production aps-environment; do
		case "$ent" in *"$want"*) ;; *) echo "$1 lacks the entitlement $want" >&2; exit 1;; esac
	done
	[ "$(/usr/libexec/PlistBuddy -c "Print :SnakeICloud" "$1/Info.plist" 2>/dev/null)" = iCloud.com.ariuan.snake ] \
		|| { echo "$1 does not name its iCloud container" >&2; exit 1; }
	# The widgets read the state's copy from the app group, the Focus
	# filter leaves its wish there, and Safari's extension asks through it.
	for f in "$1/PlugIns/SnakeWidgets.appex" "$1/PlugIns/SnakeSafari.appex" "$1/Extensions/SnakeFocusFilter.appex"; do
		ent=$(codesign -d --entitlements - --xml "$f" 2>/dev/null) || ent=
		case "$ent" in *group.com.ariuan.snake*) ;; *) echo "$f lacks the app group" >&2; exit 1;; esac
	done
}
refusals='(Validation failed|Invalid|Missing|Unsupported|Unable to parse|Upload limit|This bundle|The bundle|The app|The extension|The Safari|The manifest|Your app|Your extension)[^{}=;]*[^{}=; ]'
private='@|team|account|certificate|identity|identities|profile|developer|distribution|apple id|issuer|user|key|token|sign|/Users'
phrases='ITMS-[0-9]+|Cloud signing permission error|No Accounts|Failed to Use Accounts|No Team Found in Archive|No profiles for .com\.ariuan\.snake(\.[a-z]+)?. were found|No signing certificate|maximum number of certificates|requires a provisioning profile|doesn.t (include|support|match) the [A-Za-z .-]*(capability|entitlement)|doesn.t (include|support) the iCloud\.com\.ariuan\.snake iCloud Container|Unable to authenticate|[Aa]uthentication (failed|credentials are missing or invalid)|NOT_AUTHORIZED|FORBIDDEN[A-Z._]*|agreement[a-z ]* (missing|expired|updated)|[Rr]equired agreement|bundle version must be higher|already been used|status code:? [0-9]+|HTTP [0-9]{3}|timed out|network connection was lost|EXPORT FAILED|EXPORT SUCCEEDED'
if [ "$what" != upload ]; then
	sh scripts/check-intents.sh
	# Without the core the app builds but routes nothing.
	if [ ! -d Kit/Frameworks/Mobile.xcframework ]; then
		echo "the routing core is missing: run  sh scripts/build-core.sh ../../snake-core" >&2
		exit 1
	fi
	rm -rf "$archive"
	if [ "$what" = archive ]; then
		set -- -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM"
	else
		set -- CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=
	fi
	logged build/archive.log xcodebuild -project Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "generic/platform=iOS" -archivePath "$archive" -derivedDataPath build/dd-release \
		-skipPackagePluginValidation "$@" archive
	if [ "$what" = archive-adhoc ]; then
		# Inside out: what is in the app first, the app last.
		app=$archive/Products/Applications/Snake.app
		for f in "$app"/Frameworks/*; do
			[ ! -e "$f" ] || codesign --force --sign - "$f"
		done
		codesign --force --sign - --entitlements Support/Tunnel.entitlements "$app/PlugIns/SnakeTunnel.appex"
		codesign --force --sign - --entitlements Support/Widgets.entitlements "$app/PlugIns/SnakeWidgets.appex"
		codesign --force --sign - --entitlements Support/Safari.entitlements "$app/PlugIns/SnakeSafari.appex"
		codesign --force --sign - --entitlements Support/Focus.entitlements "$app/Extensions/SnakeFocusFilter.appex"
		codesign --force --sign - --entitlements Support/Snake.entitlements "$app"
		codesign --verify --deep --strict "$app"
		# The export takes the entitlements from these signatures.
		entitled "$app"
	fi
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
# An archive built without an account does not name its team.
props="$archive/Info.plist"
if ! /usr/libexec/PlistBuddy -c "Print :ApplicationProperties:Team" "$props" >/dev/null 2>&1; then
	/usr/libexec/PlistBuddy -c "Add :ApplicationProperties:Team string $TEAM" "$props"
fi
set --
if [ -n "${ASC_KEY_PATH:-}" ]; then
	set -- -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "${ASC_KEY_ID:?}" \
		-authenticationKeyIssuerID "${ASC_ISSUER_ID:?}"
fi
rm -rf build/export build/check
if [ -n "${ASC_KEY_PATH:-}" ]; then
	# The archive was not signed by the account: sign it here first and
	# look at the result before anything is sent.
	sed 's|<string>upload</string>|<string>export</string>|' build/ExportOptions.plist > build/CheckOptions.plist
	logged build/check.log xcodebuild -exportArchive -archivePath "$archive" -exportPath build/check \
		-exportOptionsPlist build/CheckOptions.plist -allowProvisioningUpdates "$@"
	unzip -q build/check/*.ipa -d build/check
	entitled build/check/Payload/Snake.app
	# "development" would send iCloud's notices to the wrong server.
	codesign -d --entitlements build/check/app.plist --xml build/check/Payload/Snake.app 2>/dev/null
	[ "$(/usr/libexec/PlistBuddy -c "Print :aps-environment" build/check/app.plist 2>/dev/null)" = production ] \
		|| { echo "the app is not signed for production push notices" >&2; exit 1; }
	echo "signed by Apple, with what the VPN needs"
	[ "${SEND:-true}" != false ] || { echo "not sent (SEND=false)"; exit 0; }
fi
logged build/upload.log xcodebuild -exportArchive -archivePath "$archive" -exportPath build/export \
	-exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates "$@"
[ -n "${ASC_KEY_PATH:-}" ] || tail -3 build/upload.log
echo "uploaded; App Store Connect > Snake > TestFlight shows it once Apple has processed it"
