#!/bin/sh
# Signs build/Snake.app for download outside the App Store, has Apple
# check it ("notarization") and packs it as build/Snake.dmg.
#
#   TEAM=ABCDE12345 DOWNLOAD=<build number> SNAKED=... sh scripts/bundle.sh
#   TEAM=ABCDE12345 sh scripts/dmg.sh release
#   TEAM=ABCDE12345 sh scripts/dmg.sh try       no certificate, not for others
#
# "release" needs a "Developer ID Application" certificate, which only the
# account holder can make (Apple: "Create Developer ID certificates"), and
# an App Store Connect API key:
#   DEVID_P12, DEVID_P12_PASSWORD         files with the certificate and its
#                                         private key (.p12) and its password
#   ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID   the API key (.p8 file)
#
# It runs where anyone can read the output, and what codesign and Apple
# write names the account: their words are never shown.
set -eu
what=${1:-}
case "$what" in release|try) ;; *) echo "usage: TEAM=<team id> dmg.sh release|try" >&2; exit 2;; esac
: "${TEAM:?set TEAM to the 10-character team id}"
cd "$(dirname "$0")/.."
app=build/Snake.app
dmg=build/Snake.dmg
ext=$app/Contents/Library/SystemExtensions/com.ariuan.snake.proxy.systemextension
widgets=$app/Contents/PlugIns/SnakeWidgets.appex
safari=$app/Contents/PlugIns/SnakeSafari.appex
[ -d "$ext" ] && [ -d "$widgets" ] && [ -d "$safari" ] || { echo "build the app first: DOWNLOAD=... sh scripts/bundle.sh" >&2; exit 1; }
[ -f "$app/Contents/Resources/snaked" ] || [ "$what" = try ] || { echo "the app has no helper inside" >&2; exit 1; }
work=$(mktemp -d)
keychain=
mounted=
cleanup() {
	[ -z "$mounted" ] || hdiutil detach -quiet -force "$mounted" || true
	[ -z "$keychain" ] || security delete-keychain "$keychain" >/dev/null 2>&1 || true
	rm -rf "$work"
}
trap cleanup EXIT
# Runs a command without showing its words.
quiet() {
	said=$1
	shift
	"$@" > "$work/log" 2>&1 || { echo "failed: $said" >&2; exit 1; }
}
buddy() { /usr/libexec/PlistBuddy -c "$1" "$2"; }

# What the app and the extension may do. The files in Support are for
# development; a Developer ID signature needs other values (Apple:
# "Network Extensions Entitlement", app-proxy-provider-systemextension).
for name in Snake Extension Widgets Safari; do
	sed "s/\$(DEVELOPMENT_TEAM)/$TEAM/g" "Support/$name.entitlements" > "$work/$name.plist"
	! grep -q '\$(' "$work/$name.plist" || { echo "Support/$name.entitlements has a value this script does not know" >&2; exit 1; }
done
for name in Snake Extension; do
	buddy "Set :com.apple.developer.networking.networkextension:0 app-proxy-provider-systemextension" "$work/$name.plist"
done
buddy "Set :com.apple.developer.aps-environment production" "$work/Snake.plist"

if [ "$what" = release ]; then
	: "${DEVID_P12:?}" "${DEVID_P12_PASSWORD:?}" "${ASC_KEY_PATH:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"
	# Xcode adds these two by itself; they tie the app to its profile.
	buddy "Add :com.apple.application-identifier string $TEAM.com.ariuan.snake" "$work/Snake.plist"
	buddy "Add :com.apple.application-identifier string $TEAM.com.ariuan.snake.proxy" "$work/Extension.plist"
	for name in Snake Extension; do
		buddy "Add :com.apple.developer.team-identifier string $TEAM" "$work/$name.plist"
	done
	# The certificate, in a keychain of its own that goes away at the end.
	keychain=$work/sign.keychain-db
	pass=$(openssl rand -hex 24)
	quiet "make a keychain" security create-keychain -p "$pass" "$keychain"
	quiet "keep the keychain open" security set-keychain-settings -lut 7200 "$keychain"
	quiet "open the keychain" security unlock-keychain -p "$pass" "$keychain"
	quiet "read the certificate: DEVID_P12 or its password is wrong" security import "$DEVID_P12" \
		-k "$keychain" -f pkcs12 -P "$(cat "$DEVID_P12_PASSWORD")" -T /usr/bin/codesign
	quiet "allow codesign to use the certificate" security set-key-partition-list \
		-S apple-tool:,apple: -s -k "$pass" "$keychain"
	# codesign finds a certificate's issuer through the search list.
	security list-keychains -d user | tr -d '"' | sed 's/^ *//' > "$work/lists"
	set -- "$keychain"
	while IFS= read -r k; do set -- "$@" "$k"; done < "$work/lists"
	quiet "use the keychain" security list-keychains -d user -s "$@"
	security find-certificate -c "Developer ID Application" -p "$keychain" > "$work/cert.pem" 2>/dev/null \
		|| { echo "the .p12 holds no \"Developer ID Application\" certificate" >&2; exit 1; }
	openssl x509 -in "$work/cert.pem" -noout -subject -nameopt multiline 2>/dev/null \
		| grep -q "organizationalUnitName *= $TEAM\$" || { echo "the certificate is not of team $TEAM" >&2; exit 1; }
	openssl x509 -in "$work/cert.pem" -outform DER -out "$work/cert.der"
	identity=$(shasum -a 1 "$work/cert.der" | cut -d' ' -f1)
	security find-identity -v -p codesigning "$keychain" | grep -qi "$identity" \
		|| { echo "the certificate cannot sign: its private key is missing, or it is out of date" >&2; exit 1; }
	# Apple's permission for what the entitlements ask.
	python3 -I scripts/profiles.py "$work/cert.der" \
		com.ariuan.snake "$app/Contents/embedded.provisionprofile" \
		com.ariuan.snake.proxy "$ext/Contents/embedded.provisionprofile"
	# A profile without one of these would let macOS end the app at its start.
	for p in "$ext" "$app"; do
		quiet "read the profile of $(basename "$p")" \
			security cms -D -i "$p/Contents/embedded.provisionprofile" -o "$work/profile.plist"
		grep -q app-proxy-provider-systemextension "$work/profile.plist" \
			|| { echo "the profile of $(basename "$p") lacks Network Extensions" >&2; exit 1; }
	done
	# The app's is the one read last.
	for want in com.apple.developer.system-extension.install iCloud.com.ariuan.snake com.apple.developer.aps-environment; do
		grep -q "$want" "$work/profile.plist" || { echo "the app's profile lacks $want" >&2; exit 1; }
	done
	set -- --timestamp --keychain "$keychain"
else
	identity=-
	set --
fi

sign() { # what, further options
	target=$1
	shift
	quiet "sign $(basename "$target")" codesign --force --sign "$identity" --options runtime "$@" "$target"
}
# Inside out: what is in the app first, the app last.
for tool in snaked openvpn snake; do
	[ ! -f "$app/Contents/Resources/$tool" ] || sign "$app/Contents/Resources/$tool" "$@"
done
sign "$ext" --entitlements "$work/Extension.plist" "$@"
sign "$widgets" --entitlements "$work/Widgets.plist" "$@"
sign "$safari" --entitlements "$work/Safari.plist" "$@"
sign "$app" --entitlements "$work/Snake.plist" "$@"
quiet "check the signature" codesign --verify --deep --strict "$app"

# Sends a file to Apple's notary service and waits for its answer.
notarize() {
	# Sent first and waited for after, so that the submission is known by
	# its id also when the answer takes too long.
	id=
	if xcrun notarytool submit "$1" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
		--output-format json > "$work/notary.json" 2>"$work/log"; then
		id=$(plutil -extract id raw "$work/notary.json" 2>/dev/null) || id=
	fi
	if [ -z "$id" ]; then
		echo "$(basename "$1") could not be sent to Apple's check" >&2
		grep -ohE "HTTP status code: [0-9]+|[Aa]greement[a-z ]*|timed out" "$work/log" "$work/notary.json" | sort -u >&2 || true
		exit 1
	fi
	xcrun notarytool wait "$id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
		--timeout 40m > "$work/log" 2>&1 || true
	xcrun notarytool info "$id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
		--output-format json > "$work/notary.json" 2>"$work/log" || true
	status=$(plutil -extract status raw "$work/notary.json" 2>/dev/null) || status=
	case "$status" in
	Accepted) return 0 ;;
	Invalid|Rejected) echo "Apple's check did not accept $(basename "$1"):" >&2 ;;
	*) echo "no answer from Apple's check about $(basename "$1") (submission $id)" >&2; exit 1 ;;
	esac
	if xcrun notarytool log "$id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
			"$work/issues.json" >/dev/null 2>&1; then
		# Only the file inside the app and what is wrong with it.
		python3 -I -c '
import json, sys
for i in (json.load(open(sys.argv[1])).get("issues") or [])[:40]:
    print("-", i.get("path"), i.get("message"))' "$work/issues.json" >&2 || true
	fi
	exit 1
}
if [ "$what" = release ]; then
	# The app first, so that it carries Apple's answer itself: the copy in
	# Applications then opens without asking Apple.
	quiet "pack the app" ditto -c -k --keepParent "$app" "$work/Snake.zip"
	notarize "$work/Snake.zip"
	quiet "attach Apple's answer to the app" xcrun stapler staple "$app"
	echo "Apple checked the app"
fi
mkdir "$work/dmg"
quiet "copy the app" ditto "$app" "$work/dmg/Snake.app"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
# "Resource busy" happens on GitHub's Macs; it passes.
for wait in 5 20 0; do
	! hdiutil create -volname Snake -srcfolder "$work/dmg" -fs HFS+ -format ULFO -ov "$dmg" > "$work/log" 2>&1 || break
	[ "$wait" != 0 ] || { echo "failed: make the disk image" >&2; exit 1; }
	sleep "$wait"
done
if [ "$what" = release ]; then
	quiet "sign the disk image" codesign --force --sign "$identity" "$@" "$dmg"
	notarize "$dmg"
	quiet "attach Apple's answer to the disk image" xcrun stapler staple "$dmg"
	echo "Apple checked the disk image"
fi

# What a person gets: the app as it comes out of the image.
mounted=$work/mount
mkdir "$mounted"
quiet "open the disk image" hdiutil attach -nobrowse -readonly -mountpoint "$mounted" "$dmg"
quiet "check the app in the disk image" codesign --verify --deep --strict "$mounted/Snake.app"
if [ "$what" = release ]; then
	# Gatekeeper's own judgement, as on the Mac of whoever downloads it.
	spctl --assess --type execute -v "$mounted/Snake.app" > "$work/log" 2>&1 \
		&& grep -q "source=Notarized Developer ID" "$work/log" || { echo "Gatekeeper would stop the app" >&2; exit 1; }
	spctl --assess --type open --context context:primary-signature -v "$dmg" > "$work/log" 2>&1 \
		&& grep -q "source=Notarized Developer ID" "$work/log" || { echo "Gatekeeper would stop the disk image" >&2; exit 1; }
	echo "Gatekeeper lets both open"
fi
echo "$PWD/$dmg"
