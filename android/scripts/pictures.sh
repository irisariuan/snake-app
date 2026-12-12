#!/bin/sh
# Installs the demo build on the connected emulator or device, opens
# every page and saves a picture of each. Fails when the app stops by
# itself. Usage: sh scripts/pictures.sh <apk> <folder>
set -eu
APK=$1
OUT=$2
PKG=com.ariuan.snake.demo
mkdir -p "$OUT"
adb install -r "$APK"
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
# What the person's "OK" on Android's VPN question gives; the service's
# notification needs it.
adb shell appops set $PKG ACTIVATE_VPN allow
# A fresh emulator is busy for a while; its own "isn't responding"
# dialogs would cover the pictures.
adb shell settings put global hide_error_dialogs 1 || true
sleep 20
fail=0
shot() { # name, extra am arguments
	name=$1
	shift
	adb shell am force-stop $PKG
	adb logcat -b crash -c || true
	adb shell am start -W -n $PKG/com.ariuan.snake.MainActivity "$@"
	sleep 8
	crash=$(adb logcat -b crash -d | grep -v '^-----' || true)
	if [ -n "$crash" ] || ! adb shell pidof $PKG >/dev/null; then
		echo "FAIL the app stopped by itself on page $name"
		echo "$crash" | head -60
		fail=1
		return
	fi
	adb exec-out screencap -p > "$OUT/$name.png"
	echo "ok   $name"
}
shot overview-off --es page overview
shot overview --es page overview --ez on true
shot policies --es page policies --ez on true
shot tunnels --es page tunnels --ez on true
shot activity --es page activity --ez on true
shot router --es page router --ez on true
# An editor: tap the first policy (the list starts under the large title).
adb shell am force-stop $PKG
adb shell am start -W -n $PKG/com.ariuan.snake.MainActivity --es page policies --ez on true
sleep 5
adb shell input tap 400 900
sleep 3
adb exec-out screencap -p > "$OUT/policy-editor.png" || true
ls -l "$OUT"
exit $fail
