#!/bin/sh
# Starts the built app in the Simulator: runs its self test (with the
# word "core": the real routing core must be inside and pass), then
# takes a picture of every tab with sample data.
#
#   sh scripts/ci-simulator.sh [core]
set -eu
cd "$(dirname "$0")/.."
want=${1:-any}
app=build/dd/Build/Products/Debug-iphonesimulator/Snake.app
udid=$(sh scripts/simulator.sh)
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
id=com.ariuan.snake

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

echo "== pictures"
mkdir -p shots
xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
for tab in overview policies tunnels activity settings; do
	SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=$tab xcrun simctl launch "$udid" $id
	sleep 5
	xcrun simctl io "$udid" screenshot "shots/$tab.png"
	xcrun simctl terminate "$udid" $id || true
done
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=policy xcrun simctl launch "$udid" $id
sleep 5
xcrun simctl io "$udid" screenshot "shots/policy-editor.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=policy SIMCTL_CHILD_SNAKE_TEST_COMPLETE=1 xcrun simctl launch "$udid" $id
sleep 7
xcrun simctl io "$udid" screenshot "shots/rule-editor.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=routers xcrun simctl launch "$udid" $id
sleep 5
xcrun simctl io "$udid" screenshot "shots/policy-routers.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=nested xcrun simctl launch "$udid" $id
sleep 4
xcrun simctl io "$udid" screenshot "shots/policies-nested.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=refused xcrun simctl launch "$udid" $id
sleep 4
xcrun simctl io "$udid" screenshot "shots/refused.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=restart xcrun simctl launch "$udid" $id
sleep 3
xcrun simctl io "$udid" screenshot "shots/tunnel-restarting.png"
xcrun simctl terminate "$udid" $id || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=overview SIMCTL_CHILD_SNAKE_OPEN=paused xcrun simctl launch "$udid" $id
sleep 6
xcrun simctl io "$udid" screenshot "shots/paused.png"
xcrun simctl terminate "$udid" $id || true
for open in profiles profile; do
	SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=policies SIMCTL_CHILD_SNAKE_OPEN=$open xcrun simctl launch "$udid" $id
	sleep 6
	xcrun simctl io "$udid" screenshot "shots/$open.png"
	xcrun simctl terminate "$udid" $id || true
done
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=snakey xcrun simctl launch "$udid" $id
sleep 5
xcrun simctl io "$udid" screenshot "shots/tunnel-snakey.png"
xcrun simctl terminate "$udid" $id || true
for open in pair pair-icons; do
	SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=tunnels SIMCTL_CHILD_SNAKE_OPEN=$open xcrun simctl launch "$udid" $id
	sleep 6
	xcrun simctl io "$udid" screenshot "shots/$open.png"
	xcrun simctl terminate "$udid" $id || true
done
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=settings SIMCTL_CHILD_SNAKE_OPEN=global xcrun simctl launch "$udid" $id
sleep 5
xcrun simctl io "$udid" screenshot "shots/global-settings.png"
xcrun simctl terminate "$udid" $id || true
xcrun simctl ui "$udid" appearance dark || true
SIMCTL_CHILD_SNAKE_DEMO=1 SIMCTL_CHILD_SNAKE_TAB=overview xcrun simctl launch "$udid" $id
sleep 5
xcrun simctl io "$udid" screenshot "shots/overview-dark.png"
xcrun simctl terminate "$udid" $id || true
xcrun simctl ui "$udid" appearance light || true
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
