#!/bin/sh
# Starts the built app in the Simulator: runs its self test (with the
# word "core": the real routing core must be inside and pass), then
# takes a picture of every tab with sample data.
#
#   sh scripts/ci-simulator.sh [core|any] [i/n]
#
# With i/n (like 1/2) it takes every n-th picture starting at the i-th,
# so that n Simulators share the work; the self test runs in part n
# (which has the fewest pictures). SNAKE_NO_PICTURES=1: the self test alone.
set -eu
cd "$(dirname "$0")/.."
want=${1:-any}
PART=${2:-1/1}
PART_I=${PART%/*}
PART_N=${PART#*/}
case "$PART_I$PART_N" in *[!0-9]*|'') echo "part must look like 1/2" >&2; exit 2;; esac
[ "$PART_I" -ge 1 ] && [ "$PART_I" -le "$PART_N" ] || { echo "part $PART: i must be 1..n" >&2; exit 2; }
app=build/dd/Build/Products/Debug-iphonesimulator/Snake.app
udid=$(sh scripts/simulator.sh)
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b
# The keyboard's own page about sliding to type, shown once, would hide the
# suggestions in the pictures. Apple does not document this setting.
for domain in -g com.apple.keyboard.preferences com.apple.Preferences; do
	xcrun simctl spawn "$udid" defaults write "$domain" DidShowContinuousPathIntroduction -bool true || true
done
xcrun simctl install "$udid" "$app"
id=com.ariuan.snake

if [ "$PART_I" -eq "$PART_N" ]; then
	echo "== self test"
	# SNAKE_SELFTEST_OVPN (an OpenVPN profile, base64) makes the app also
	# connect that tunnel with the core.
	SIMCTL_CHILD_SNAKE_SELFTEST=$want SIMCTL_CHILD_SNAKE_SELFTEST_OVPN=${SNAKE_SELFTEST_OVPN:-} xcrun simctl launch "$udid" $id
	data=$(xcrun simctl get_app_container "$udid" $id data)
	i=0
	while [ ! -f "$data/Documents/selftest.txt" ] && [ $i -lt 90 ]; do sleep 1; i=$((i + 1)); done
	xcrun simctl terminate "$udid" $id || true
	if [ ! -f "$data/Documents/selftest.txt" ]; then
		echo "the app wrote no self test result"
		xcrun simctl spawn "$udid" log show --last 2m --predicate 'process == "Snake"' --style compact | tail -60 || true
		exit 1
	fi
	cat "$data/Documents/selftest.txt"
	grep -q "^RESULT pass" "$data/Documents/selftest.txt"
else
	# The first launch after installing is slower: not in a picture.
	SIMCTL_CHILD_SNAKE_DEMO=1 xcrun simctl launch "$udid" $id
	sleep 5
	xcrun simctl terminate "$udid" $id || true
fi

[ -z "${SNAKE_NO_PICTURES:-}" ] || exit 0

echo "== pictures (part $PART)"
mkdir -p shots
xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
n=0
# shot <name> <seconds to wait> [NAME=value ...]: starts the app with
# sample data and those SNAKE_ settings, waits, takes a picture. The
# picture is this part's when its number falls to it.
shot() {
	name=$1
	wait=$2
	shift 2
	n=$((n + 1))
	[ $(((n - 1) % PART_N + 1)) -eq "$PART_I" ] || return 0
	env SIMCTL_CHILD_SNAKE_DEMO=1 "$@" xcrun simctl launch "$udid" $id
	sleep "$wait"
	xcrun simctl io "$udid" screenshot "shots/$name.png"
	xcrun simctl terminate "$udid" $id || true
}
# The countdown of a pause, as other apps see it: the Dynamic Island.
countdown() {
	n=$((n + 1))
	[ $(((n - 1) % PART_N + 1)) -eq "$PART_I" ] || return 0
	env SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_OPEN=paused xcrun simctl launch "$udid" $id
	sleep 6
	xcrun simctl launch "$udid" com.apple.Preferences
	sleep 4
	# Without the mask the picture leaves the island out.
	xcrun simctl io "$udid" screenshot --mask=black shots/pause-countdown.png
	xcrun simctl terminate "$udid" com.apple.Preferences || true
	xcrun simctl terminate "$udid" $id || true
}
for tab in overview policies tunnels devices activity; do
	shot "$tab" 5 SIMCTL_CHILD_SNAKE_TAB=$tab
done
shot policy-editor 5 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=policy
shot rule-editor 7 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=policy SIMCTL_CHILD_SNAKE_TEST_COMPLETE=1
shot rule-options 14 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=policy "SIMCTL_CHILD_SNAKE_TEST_COMPLETE=drop["
shot exit 5 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=exit
shot exit-router 5 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=exit-router
shot policy-mitm 5 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=mitm
shot policies-nested 4 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=nested
shot policy-path 5 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=path
shot refused 4 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=refused
shot tunnel-restarting 3 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=restart
shot paused 6 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=paused
countdown
for open in profiles profile lists list extensions extensions-allow extensions-permissions extensions-storage extensions-edit extensions-try; do
	shot "$open" 6 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=$open
done
shot tunnel-snakey 5 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=snakey
for open in pair pair-icons; do
	shot "$open" 6 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=$open
done
shot global-settings 5 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=global
shot policy-sync 7 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=settings SIMCTL_CHILD_SNAKE_TEST_SYNC=1
shot diagnostics 5 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=diagnostics
shot settings-interception 6 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=interception
shot policy-content-rule 7 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=mitm SIMCTL_CHILD_SNAKE_TEST_RULE=1
for open in activity-live activity-request activity-picture activity-messages activity-paused activity-answer; do
	shot "$open" 9 SIMCTL_CHILD_SNAKE_TAB=activity SIMCTL_CHILD_SNAKE_OPEN=$open
done
shot activity-rule 10 SIMCTL_CHILD_SNAKE_TAB=activity SIMCTL_CHILD_SNAKE_OPEN=activity-request SIMCTL_CHILD_SNAKE_TEST_NEW_RULE=1
for open in computers computers-computer computers-card computers-policies computers-tunnels computers-activity computers-routers computers-server computers-add computers-pair computers-client; do
	shot "$open" 7 SIMCTL_CHILD_SNAKE_TAB=devices SIMCTL_CHILD_SNAKE_OPEN=$open
done
# Dark mode: only the part that takes this picture switches.
if [ $((n % PART_N + 1)) -eq "$PART_I" ]; then
	xcrun simctl ui "$udid" appearance dark || true
	shot overview-dark 5 SIMCTL_CHILD_SNAKE_TAB=overview
	xcrun simctl ui "$udid" appearance light || true
fi
ls -l shots
# Crash reports of the app, if any picture caught it gone.
for f in "$HOME"/Library/Logs/DiagnosticReports/Snake*.ips; do
	[ -f "$f" ] || continue
	echo "=== crash report $f"
	python3 - "$f" <<'PY' || head -c 4000 "$f"
import json, sys
text = open(sys.argv[1]).read()
head, _, body = text.partition("\n")
d = json.loads(body)
print(d.get("exception"), d.get("termination", {}).get("indicator"))
for a in (d.get("asi") or {}).values():
    print("asi:", a)
images = d.get("usedImages", [])
for t in d.get("threads", []):
    if not t.get("triggered"):
        continue
    for fr in t.get("frames", [])[:40]:
        img = images[fr["imageIndex"]].get("name", "?") if fr.get("imageIndex", -1) < len(images) else "?"
        print(" ", img, fr.get("symbol", hex(fr.get("imageOffset", 0))))
PY
done
# Small copies as text: artifacts cannot be fetched from everywhere,
# the job log can.
for f in shots/*.png; do
	sips -s format jpeg -s formatOptions 50 -Z 1300 "$f" --out "${f%.png}.jpg" >/dev/null
	echo "BEGIN-PICTURE $(basename "${f%.png}")"
	base64 -i "${f%.png}.jpg" | fold -w 4000
	echo "END-PICTURE"
done
