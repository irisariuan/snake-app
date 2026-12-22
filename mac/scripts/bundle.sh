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
# a Developer ID signature from the paid Apple developer program.
#
# TEAM=ABCDE12345 (the id of a paid Apple developer team whose account is
# in Xcode) signs the app with that team instead, for this Mac, and puts
# the network extension (Extension/) inside, which macOS loads only from
# an app signed so and kept in the Applications folder. Xcode registers
# the app's ids and this Mac with the team by itself. Without TEAM the
# app has no extension and works as it did without one.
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
# Leaves out whatever may be a person's name: every quoted text but the
# app's own ids, mail addresses, certificates, home folders.
nameless() {
	perl -CSD -Mutf8 -pe '
		s/[\w.%+-]+\@[\w.-]+/<mail>/g;
		s/(Apple Development|Developer ID Application|Mac Developer|Apple Distribution): .*/$1: <name>/g;
		s/(["“\x27‘])(?!com\.(ariuan|apple)\.)[^"”\x27’]*(["”\x27’])/$1<left out>$3/g;
		s{/Users/[^/\s]+}{~}g'
}
if [ -n "${TEAM:-}" ]; then
	dd="$out/xcode-signed"
	mkdir -p "$out"
	# The number tells macOS that an extension is newer than the one it has.
	if ! xcodebuild -project Xcode/Snake.xcodeproj -scheme Snake -configuration Release \
		-destination "platform=macOS" -derivedDataPath "$dd" -skipPackagePluginValidation \
		-allowProvisioningUpdates -allowProvisioningDeviceRegistration \
		DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" SNAKE_SIGNED=YES \
		CURRENT_PROJECT_VERSION="$(date -u +%Y%m%d.%H%M)" build > "$out/xcodebuild.log" 2>&1; then
		# The log may name the account, its team and certificates.
		grep -E "error:|BUILD|ld:" "$out/xcodebuild.log" | sort -u | head -40 | nameless >&2
		echo "the signed build failed; the whole log is $out/xcodebuild.log" >&2
		exit 1
	fi
	rm -rf "$app"
	cp -R "$dd/Build/Products/Release/Snake.app" "$app"
	mkdir -p "$app/Contents/Resources"
	[ -d "$app/Contents/Library/SystemExtensions/com.ariuan.snake.proxy.systemextension" ] \
		|| { echo "the network extension is not in the app" >&2; exit 1; }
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
if [ -n "${SNAKED:-}" ]; then
	# A helper built with plain "go build" has no OpenVPN. Build it with
	# snake-core's scripts/build-mac-helper.sh, or set ALLOW_NO_OPENVPN=1.
	if command -v go >/dev/null 2>&1 && [ -z "${ALLOW_NO_OPENVPN:-}" ] \
		&& ! go version -m "$SNAKED" | grep -q 'tags=.*openvpn3'; then
		echo "$SNAKED was built without OpenVPN." >&2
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
		echo "note: no openvpn next to $SNAKED; the app is built without it (no OpenVPN server)" >&2
	fi
	# The command line tool, built next to the helper by snake-core's
	# scripts/build-mac-helper.sh (or named with SNAKE_CLI=...).
	SNAKE_CLI=${SNAKE_CLI:-$(dirname "$SNAKED")/snake}
fi
if [ -n "${SNAKE_CLI:-}" ] && [ -f "$SNAKE_CLI" ]; then
	cp "$SNAKE_CLI" "$app/Contents/Resources/snake"
	chmod 755 "$app/Contents/Resources/snake"
elif [ -n "${SNAKED:-}" ]; then
	echo "note: no command line tool at $SNAKE_CLI; the app is built without it" >&2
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
		cat "$work/log" >&2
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
	seal > "$signing/log" 2>&1 || { nameless < "$signing/log" >&2; echo "signing the app failed" >&2; exit 1; }
	rm -rf "$signing"
	echo "move it to /Applications, open it, and turn the extension on on the Helper page"
fi
echo "$app"
