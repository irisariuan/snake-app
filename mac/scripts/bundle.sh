#!/bin/sh
# Builds Snake.app (with Xcode when it is installed, see below).
#
#   sh scripts/bundle.sh [output folder]
#
# SNAKED=/path/to/snaked puts the routing helper inside the app, so the
# Helper page can install it (with the openvpn program and the snake
# command line tool found next to it). Without it the app still runs, and shows
# sample data when started with SNAKE_DEMO=1.
#
# The app is signed ad hoc ("-"): it runs on the Mac that built it. A
# copy downloaded from elsewhere is stopped by Gatekeeper, which needs
# a Developer ID signature from the paid Apple developer program:
# scripts/dmg.sh makes that copy.
#
# TEAM=ABCDE12345 (the id of a paid Apple developer team whose account is
# in Xcode) signs the app with that team instead, for this Mac, and puts
# the network extension (Extension/), the widgets (Widgets/) and Safari's
# extension (../browser) inside.
# macOS loads the extension only from an app signed so and kept in the
# Applications folder. Xcode registers the app's ids and this Mac with the
# team by itself. Without TEAM the app has neither and works as it did
# without them.
#
# DOWNLOAD=<build number> with TEAM makes the app that scripts/dmg.sh signs
# for download: the extension and the widgets are inside, but no account or
# certificate is used here (.github/workflows/mac-dmg.yml). It is for Macs
# with Apple silicon, as the helper is.
set -eu
# Paths given relative to where the script was started from.
if [ -n "${SNAKED:-}" ]; then
	[ -f "$SNAKED" ] || { echo "SNAKED: no file at $SNAKED" >&2; exit 1; }
	SNAKED=$(cd "$(dirname "$SNAKED")" && pwd)/$(basename "$SNAKED")
fi
if [ -n "${SNAKE_CLI:-}" ] && [ -f "$SNAKE_CLI" ]; then
	SNAKE_CLI=$(cd "$(dirname "$SNAKE_CLI")" && pwd)/$(basename "$SNAKE_CLI")
fi
cd "$(dirname "$0")/.."
out=${1:-build}
app="$out/Snake.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# The app is built by Xcode (Xcode/Snake.xcodeproj: the same sources and
# SnakeKit from this package), because in CI only the Xcode build made
# the App Intents metadata (Contents/Resources/Metadata.appintents) that the
# Shortcuts app, Spotlight and Siri read the app's actions from (Apple:
# "App Shortcuts"; Intents.swift). Where xcodebuild cannot run (only the
# Command Line Tools), swift build makes the same app without those
# actions. SWIFT_BUILD=1 picks that way on purpose.
xcode_ok=""
identity=-
# Says why a signed build failed. What Xcode and codesign write can name
# the person, their account, team and certificates, so none of it is
# repeated: only errors in this project's own files, and what is known.
explain_signing() {
	grep -oE "/(mac/(Sources|Extension|Widgets)|ios/WidgetViews|browser/safari)/[A-Za-z/]+\.swift:[0-9]+:[0-9]+: error: [^\"]*" "$1" | sed "s|/Users/[^/]*|~|g" | sort -u | head -20
	while read -r line; do
		! grep -qiE "${line%|*}" "$1" || echo "- ${line##*|}"
	done <<-'EOF'
		do not support the|Personal development team|this team cannot sign a network extension: it needs the paid developer program
		No Account for Team|Xcode has no account for this team id: Xcode > Settings > Accounts
		No profiles for|Xcode could not make a provisioning profile
		No signing certificate|there is no development certificate: Xcode > Settings > Accounts > Manage Certificates
		license agreement|PLA Update|the developer program's agreement waits to be accepted on developer.apple.com
		Undefined symbol|the linker misses something
		errSecInternalComponent|User interaction is not allowed|the keychain is locked, or not allowed to be used here: run this in Terminal
		ambiguous .matches|the certificate is in the keychain more than once
	EOF
}
if [ -n "${DOWNLOAD:-}" ]; then
	: "${TEAM:?DOWNLOAD needs TEAM, the id of the team that signs it later}"
	dd="$out/xcode-download"
	mkdir -p "$out"
	if ! xcodebuild -project Xcode/Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "generic/platform=macOS" -derivedDataPath "$dd" -skipPackagePluginValidation \
		ARCHS=arm64 DEVELOPMENT_TEAM="$TEAM" CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$DOWNLOAD" build > "$out/xcodebuild.log" 2>&1; then
		grep -E "error|BUILD|ld:" "$out/xcodebuild.log" | head -60 >&2
		exit 1
	fi
	rm -rf "$app"
	cp -R "$dd/Build/Products/Release/Snake.app" "$app"
	mkdir -p "$app/Contents/Resources"
	for part in Library/SystemExtensions/com.ariuan.snake.proxy.systemextension PlugIns/SnakeWidgets.appex \
		PlugIns/SnakeSafari.appex Resources/Metadata.appintents; do
		[ -d "$app/Contents/$part" ] || { echo "the app lacks $part" >&2; exit 1; }
	done
	xcode_ok=1
	echo "built with Xcode for download, not signed yet"
elif [ -n "${TEAM:-}" ]; then
	dd="$out/xcode-signed"
	mkdir -p "$out"
	# The number tells macOS that an extension is newer than the one it has.
	if ! xcodebuild -project Xcode/Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "platform=macOS" -derivedDataPath "$dd" -skipPackagePluginValidation \
		-allowProvisioningUpdates -allowProvisioningDeviceRegistration \
		DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" SNAKE_SIGNED=YES \
		CURRENT_PROJECT_VERSION="$(date -u +%Y%m%d.%H%M)" build > "$out/xcodebuild.log" 2>&1; then
		explain_signing "$out/xcodebuild.log" >&2
		echo "the signed build failed; the whole log is $out/xcodebuild.log (it may name your account)" >&2
		exit 1
	fi
	rm -rf "$app"
	cp -R "$dd/Build/Products/Release/Snake.app" "$app"
	mkdir -p "$app/Contents/Resources"
	[ -d "$app/Contents/Library/SystemExtensions/com.ariuan.snake.proxy.systemextension" ] \
		|| { echo "the network extension is not in the app" >&2; exit 1; }
	[ -d "$app/Contents/PlugIns/SnakeWidgets.appex" ] || { echo "the widgets are not in the app" >&2; exit 1; }
	[ -d "$app/Contents/PlugIns/SnakeSafari.appex" ] || { echo "Safari's extension is not in the app" >&2; exit 1; }
	# Signed again below with the same certificate and entitlements, once
	# the helper is inside. The certificate goes by its hash, not its name.
	signing=$(mktemp -d)
	codesign -d --extract-certificates="$signing/cert" "$app" 2>/dev/null
	identity=$(shasum -a 1 "$signing/cert0" | cut -d' ' -f1)
	codesign -d --entitlements "$signing/entitlements.plist" --xml "$app" 2>/dev/null
	plutil -lint "$signing/entitlements.plist" >/dev/null
	xcode_ok=1
	echo "built with Xcode, signed with team $TEAM, with the network extension"
elif [ -z "${SWIFT_BUILD:-}" ] && xcodebuild -version >/dev/null 2>&1; then
	dd="$out/xcode"
	mkdir -p "$out"
	if xcodebuild -project Xcode/Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "generic/platform=macOS" -derivedDataPath "$dd" -skipPackagePluginValidation \
		CODE_SIGNING_ALLOWED=NO build > "$out/xcodebuild.log" 2>&1; then
		built="$dd/Build/Products/Release/Snake.app"
		cp "$built/Contents/MacOS/Snake" "$app/Contents/MacOS/Snake"
		if [ -d "$built/Contents/Resources/Metadata.appintents" ]; then
			cp -R "$built/Contents/Resources/Metadata.appintents" "$app/Contents/Resources/"
		else
			echo "warning: Xcode wrote no App Intents metadata; Shortcuts will not list Snake's actions" >&2
		fi
		xcode_ok=1
		echo "built with Xcode"
	else
		grep -E "error|BUILD|ld:" "$out/xcodebuild.log" | head -60 >&2
		echo "warning: the Xcode build failed (log: $out/xcodebuild.log); building with swift build, without Shortcuts actions" >&2
	fi
fi
if [ -z "$xcode_ok" ]; then
	swift build -c release
	bin=$(swift build -c release --show-bin-path)
	cp "$bin/Snake" "$app/Contents/MacOS/Snake"
fi
cp Support/Info.plist "$app/Contents/Info.plist"
# The folder the app shares with its widgets, which only a build signed by
# a team has (Support/Snake.entitlements, Support/Widgets.entitlements).
[ "$identity" = - ] && [ -z "${DOWNLOAD:-}" ] || plutil -insert SnakeAppGroup -string "$TEAM.com.ariuan.snake" "$app/Contents/Info.plist"
# The commit it is built from, for the notice that GitHub has a newer one
# (AppUpdate.swift). A copy without git has none.
if commit=$(git rev-parse HEAD 2>/dev/null); then
	plutil -insert SnakeCommit -string "$commit" "$app/Contents/Info.plist"
fi
# Policies through iCloud: only in an app signed for it, as CloudKit ends
# one that is not.
if [ "$identity" != - ] && grep -q iCloud.com.ariuan.snake "$signing/entitlements.plist"; then
	plutil -insert SnakeICloud -string iCloud.com.ariuan.snake "$app/Contents/Info.plist"
fi
# scripts/dmg.sh signs with the iCloud entitlement, and stops without it.
if [ -n "${DOWNLOAD:-}" ]; then
	plutil -insert SnakeICloud -string iCloud.com.ariuan.snake "$app/Contents/Info.plist"
	plutil -replace CFBundleVersion -string "$DOWNLOAD" "$app/Contents/Info.plist"
fi
# The translations (written by i18n/phrases.py). macOS offers the app in
# the languages whose folders are here.
cp -R Support/Localization/*.lproj "$app/Contents/Resources/"
if [ -n "${SNAKED:-}" ]; then
	# A helper built with plain "go build" has no OpenVPN. Build it with
	# snake-core's scripts/build-mac-helper.sh, or set ALLOW_NO_OPENVPN=1.
	if command -v go >/dev/null 2>&1 && [ -z "${ALLOW_NO_OPENVPN:-}" ] \
		&& ! go version -m "$SNAKED" | grep -q 'tags=.*openvpn3'; then
		echo "$(basename "$SNAKED") was built without OpenVPN." >&2
		echo "Build it in snake-core with:  sh scripts/build-mac-helper.sh" >&2
		echo "(or set ALLOW_NO_OPENVPN=1 to bundle it anyway)" >&2
		exit 1
	fi
	cp "$SNAKED" "$app/Contents/Resources/snaked"
	chmod 755 "$app/Contents/Resources/snaked"
	# The openvpn program (OpenVPN 2, GPLv2) for the helper's OpenVPN
	# server, built next to the helper by snake-core's
	# scripts/build-mac-helper.sh; the helper copies it beside itself
	# when installed. Without it the OpenVPN server says how to get it.
	if [ -f "$(dirname "$SNAKED")/openvpn" ]; then
		ovpn="$app/Contents/Resources/openvpn"
		cp "$(dirname "$SNAKED")/openvpn" "$ovpn"
		chmod 755 "$ovpn"
		# Only the system's libraries (not Homebrew's openvpn, which
		# would not run on another Mac), and the version the helper
		# expects (snake-core scripts/build-mac-openvpn.sh).
		if otool -L "$ovpn" | tail -n +2 | grep -vqE '^[[:space:]]+/(usr/lib|System)/'; then
			otool -L "$ovpn" >&2
			echo "$ovpn needs libraries outside the system: build it with snake-core's scripts/build-mac-openvpn.sh" >&2
			exit 1
		fi
		case "$("$ovpn" --version | head -1)" in
		"OpenVPN 2.7.10 "*) ;;
		*) echo "$ovpn is not OpenVPN 2.7.10: $("$ovpn" --version | head -1)" >&2; exit 1 ;;
		esac
		mkdir -p "$app/Contents/Resources/openvpn-licence"
		cp ../third-party/openvpn/* "$app/Contents/Resources/openvpn-licence/"
		# Which OpenSSL is linked in ("library versions: OpenSSL 3.x.y").
		"$ovpn" --version > "$app/Contents/Resources/openvpn-licence/VERSION.txt" || true
	else
		echo "note: no openvpn next to $(basename "$SNAKED"); the app is built without it (no OpenVPN server)" >&2
	fi
	# The command line tool, built next to the helper by snake-core's
	# scripts/build-mac-helper.sh (or named with SNAKE_CLI=...).
	SNAKE_CLI=${SNAKE_CLI:-$(dirname "$SNAKED")/snake}
fi
if [ -n "${SNAKE_CLI:-}" ] && [ -f "$SNAKE_CLI" ]; then
	cp "$SNAKE_CLI" "$app/Contents/Resources/snake"
	chmod 755 "$app/Contents/Resources/snake"
elif [ -n "${SNAKED:-}" ]; then
	echo "note: no command line tool $(basename "$SNAKE_CLI"); the app is built without it" >&2
fi
# The app icon is an Icon Composer file (Support/Snake.icon, made by the
# project's owner; the original is in the snake repository). Xcode's
# asset compiler turns it into the Assets.car the system reads; the
# name given to --app-icon must be the file's name (Apple: "Creating
# your app icon using Icon Composer"). It also writes the Info.plist
# keys that point at the icon, which are merged in here.
#
# A file saved by a newer Icon Composer than the Xcode that builds may
# list features that Xcode does not know ("features": ["refractivity"]
# from Xcode 27's Icon Composer makes Xcode 26.4 to 26.6 refuse the
# whole file; seen on GitHub's macos-26 runner). Then the build tries
# again without that list: the icon is the same, drawn without the
# effects only the newer system has.
icon() {
	rm -rf "$work/out" && mkdir "$work/out"
	xcrun actool "$1" --compile "$work/out" \
		--output-format human-readable-text --notices --warnings \
		--output-partial-info-plist "$work/icon.plist" \
		--app-icon Snake --include-all-app-icons \
		--enable-on-demand-resources NO --development-region en \
		--target-device mac --minimum-deployment-target 26.0 --platform macosx \
		> "$work/log" 2>&1 && [ -f "$work/out/Assets.car" ]
}
if xcrun --find actool >/dev/null 2>&1; then
	work=$(mktemp -d)
	how="as made"
	if ! icon Support/Snake.icon; then
		how="without the features this Xcode does not know"
		cp -R Support/Snake.icon "$work/Snake.icon"
		plutil -remove features "$work/Snake.icon/icon.json" >/dev/null 2>&1 || true
		icon "$work/Snake.icon" || how=""
	fi
	if [ -n "$how" ]; then
		cp "$work"/out/* "$app/Contents/Resources/"
		/usr/libexec/PlistBuddy -c "Merge $work/icon.plist" "$app/Contents/Info.plist"
		echo "icon ($how): $(ls "$work/out" | tr '\n' ' ')"
	else
		sed "s|/Users/[^/]*|~|g" "$work/log" >&2
		echo "warning: the app icon could not be compiled; the app gets the default icon" >&2
	fi
	rm -rf "$work"
else
	echo "warning: actool not found (needs Xcode); the app gets the default icon" >&2
fi
if [ "$identity" = - ]; then
	codesign --force --deep --sign - "$app"
else
	seal() {
		for tool in snaked openvpn snake; do
			[ ! -f "$app/Contents/Resources/$tool" ] \
				|| codesign --force --sign "$identity" "$app/Contents/Resources/$tool" || return 1
		done
		codesign --force --sign "$identity" --entitlements "$signing/entitlements.plist" "$app" \
			&& codesign --verify --deep --strict "$app"
	}
	seal > "$signing/log" 2>&1 || {
		cp "$signing/log" "$out/codesign.log"
		rm -rf "$signing"
		explain_signing "$out/codesign.log" >&2
		echo "signing the app failed; the log is $out/codesign.log (it may name your account)" >&2
		exit 1
	}
	rm -rf "$signing"
	echo "move it to /Applications, open it, and turn the extension on on the Helper page"
fi
echo "$app"
# (tries the app's build; taken out before the merge)
