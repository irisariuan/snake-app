#!/bin/sh
# Installs the demo build on the connected emulator or device, opens
# every page and saves a picture of each. Fails when the app stops by
# itself. Usage: sh scripts/pictures.sh <apk> <folder> [i/n]
# With i/n (like 1/2) it takes every n-th picture starting at the i-th,
# so that n emulators share the work; the restart check runs in part n.
set -eu
APK=$1
OUT=$2
PART=${3:-1/1}
PART_I=${PART%/*}
PART_N=${PART#*/}
case "$PART_I$PART_N" in *[!0-9]*|'') echo "part must look like 1/2" >&2; exit 2;; esac
[ "$PART_I" -ge 1 ] && [ "$PART_I" -le "$PART_N" ] || { echo "part $PART: i must be 1..n" >&2; exit 2; }
n=0
PKG=com.ariuan.snake.demo
mkdir -p "$OUT"
adb install -r "$APK"
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
# A fresh emulator is busy for a while; its own "isn't responding"
# dialogs would cover the pictures.
adb shell settings put global hide_error_dialogs 1 || true
sleep 20
fail=0
shot() { # name, extra am arguments
	name=$1
	shift
	n=$((n + 1))
	[ $(((n - 1) % PART_N + 1)) -eq "$PART_I" ] || return 0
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
shot policies-closed --es page policies --ez on true --es closed Office
shot policies-reorder --es page policies --ez on true --es screen reorder
shot policies-test --es page policies --ez on true --es screen test
shot policies-path --es page policies --ez on true --es screen path
shot tunnels --es page tunnels --ez on true
shot tunnels-restart --es page tunnels --ez on true --es restart tokyo
shot activity --es page activity --ez on true
shot router --es page router --ez on true
# The editors, opened by the demo build's own start arguments.
shot policy-rules --es page policies --ez on true --ei policy 1 --es tab rules
shot rule-editor --es page policies --ez on true --ei policy 1 --es tab rules --ez rules true
shot policy-away --es page policies --ez on true --ei policy 3 --es tab away
shot policy-routers --es page policies --ez on true --ei policy 1 --es tab routers
shot policy-routers-other --es page policies --ez on true --ei policy 1 --es tab routers --es router other
shot policy-routers-flat --es page policies --ez on true --ei policy 2 --es tab routers
shot policy-leak --es page policies --ez on true --ei policy 1 --es tab leak-protection
shot policy-mitm --es page policies --ez on true --ei policy 1 --es tab mitm
shot policy-content-rule --es page policies --ez on true --ei policy 1 --es tab mitm --ez rules true
shot settings --es page policies --ez on true --es screen settings
shot folder --es page policies --ez on true --es folder Office
shot folder-nested --es page policies --ez on true --es folder Chat
shot router-settings --es page router --ez on true --es screen router
shot router-copy --es page router --ez on true --es screen copy
shot follow --es page router --es follow allowed --es screen follow
shot follow-waiting --es page router --es follow waiting --es screen follow
shot follow-ask --es page router --es screen follow
shot follow-list --es page policies --es follow allowed --es closed Office
shot follow-policy --es page policies --es follow allowed --ei policy 6 --es tab rules
shot follow-policy-leak --es page policies --es follow allowed --ei policy 6 --es tab leak-protection
shot tunnel-snakey --es page tunnels --ez on true --es tunnel home-vps
shot tunnel-invite --es page tunnels --ez on true --es screen invite
shot tunnel-pair --es page tunnels --ez on true --es screen pair
shot tunnel-pair-icons --es page tunnels --ez on true --es screen pair-icons
shot computers --es page router --es screen computers
shot computers-computer --es page router --es screen computers-computer
shot computers-policies --es page router --es screen computers-policies
shot computers-tunnels --es page router --es screen computers-tunnels
shot computers-routers --es page router --es screen computers-routers
shot computers-activity --es page router --es screen computers-activity
shot computers-server --es page router --es screen computers-server
shot computers-settings --es page router --es screen computers-settings
shot computers-add --es page router --es screen computers-add
shot computers-pair --es page router --es screen computers-pair
shot computers-client --es page router --es screen computers-client
shot overview-paused --es page overview --ez on true --ei pause 30
shot diagnostics --es page overview --ez on true --es screen diagnostics
shot settings-interception --es page overview --ez on true --es screen interception
shot activity-live --es page activity --ez on true --es screen activity-live
shot activity-request --es page activity --ez on true --es screen activity-request
shot activity-picture --es page activity --ez on true --es screen activity-picture
shot activity-rule --es page activity --ez on true --es screen activity-rule
shot activity-answer --es page activity --ez on true --es screen activity-answer
shot activity-messages --es page activity --ez on true --es screen activity-messages
shot rule-lists --es page policies --ez on true --es screen lists
shot rule-list --es page policies --ez on true --es screen list
shot extensions --es page policies --ez on true --es screen extensions
shot extension-allow --es page policies --ez on true --es screen extension-allow
shot mitm-update --es page policies --ez on true --es screen mitm-update
shot extension --es page policies --ez on true --es screen extension
shot extension-try --es page policies --ez on true --es screen extension-try
shot profiles --es page policies --ez on true --es screen profiles
shot profile --es page policies --ez on true --es screen profile
# Restart: a new process opens the app again, with routing back on.
if [ "$PART_I" -eq "$PART_N" ]; then
adb shell am force-stop $PKG
adb logcat -b crash -c || true
# One fresh start: a second "am start" would only bring the running task
# to the front, and the activity would never see the relaunch extra.
adb shell am start -W -n $PKG/com.ariuan.snake.MainActivity --es page overview --ez on true --ez relaunch true
before=$(adb shell pidof $PKG | tr -d '\r')
sleep 12
after=$(adb shell pidof $PKG | tr -d '\r' || true)
crash=$(adb logcat -b crash -d | grep -v '^-----' || true)
if [ -z "$after" ] || [ "$after" = "$before" ] || [ -n "$crash" ]; then
	echo "FAIL restart: process before '$before', after '$after'"
	echo "$crash" | head -40
	fail=1
else
	adb exec-out screencap -p > "$OUT/restarted.png"
	echo "ok   restart (process $before, then $after)"
fi
fi
# Where Android keeps apps (what rules by file location match).
for p in $PKG com.android.chrome com.android.settings com.android.vending; do
	echo "apk path of $p: $(adb shell pm path $p 2>/dev/null | head -1 | tr -d '\r')"
done
ls -l "$OUT"
exit $fail
