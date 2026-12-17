#!/bin/sh
# CI only: a warm iPhone Simulator, kept between runs by actions/cache.
#
# A fresh Simulator spends minutes on its first start ("Waiting on Data
# Migration", then a slow first app launch: 6.5 + 3.7 min measured on
# macos-26 on 2026-12-17). The device's folder after that first start is
# saved once and restored in later runs, so they start it warm. The
# device is one the runner image already has (scripts/simulator.sh picks
# it), so its id is the same on every runner of that image; the cache
# key names the image version, the device and the Xcode version.
# (The device's folder held all of it: 1.5 GB, 0.8 GB packed, restored
# in about 20 s; no separate dyld cache was written.)
# Only a device that has been started and shut down again, with no app
# installed, is saved: the app's self test expects a fresh app.
#
#   sh scripts/ci-sim.sh key     writes udid=, key= and devdir= to $GITHUB_OUTPUT
#   sh scripts/ci-sim.sh boot    starts booting the device in the background
#   sh scripts/ci-sim.sh wait    boots it if needed, waits until it has booted, prints how long it took
#   sh scripts/ci-sim.sh park    waits, then shuts it down (for the cache save)
set -eu
cd "$(dirname "$0")/.."
udid=$(sh scripts/simulator.sh)
log=${RUNNER_TEMP:-/tmp}/snake-sim-boot.log
# The service read the device set before the cache was restored over
# this device's folder: restart it so that it reads the restored folder.
fresh_service() {
	killall -9 com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null || true
}
case "${1:-}" in
key)
	xc=$(xcodebuild -version | shasum | cut -c1-12)
	{
		echo "udid=$udid"
		echo "key=ios-sim-v2-${ImageOS:-mac}-${ImageVersion:-unknown}-$(sw_vers -buildVersion)-$xc-$udid"
		echo "devdir=$HOME/Library/Developer/CoreSimulator/Devices/$udid"
	} | tee -a "${GITHUB_OUTPUT:-/dev/null}"
	;;
boot)
	fresh_service
	echo "simulator $udid, data $(du -sh "$HOME/Library/Developer/CoreSimulator/Devices/$udid" 2>/dev/null | cut -f1)"
	date +%s > "$log.start"
	nohup xcrun simctl bootstatus "$udid" -b > "$log" 2>&1 &
	;;
wait|park)
	# Not started by "boot" (a warm Simulator boots here, after the build).
	if [ ! -f "$log.start" ]; then
		fresh_service
		date +%s > "$log.start"
	elif [ "$1" = wait ] && [ -f "$log.parked" ]; then
		date +%s > "$log.start" # booting again after the cache save
	fi
	if ! xcrun simctl bootstatus "$udid" -b >> "$log" 2>&1; then
		echo "the simulator $udid did not boot:" >&2
		tail -20 "$log" >&2 || true
		exit 1
	fi
	start=$(cat "$log.start" 2>/dev/null || date +%s)
	echo "simulator $udid booted $(($(date +%s) - start)) s after the boot started"
	m=$(grep -E "Migration Elapsed" "$log" 2>/dev/null | tail -1 || true)
	echo "${m:-no data migration}"
	if [ "$1" = park ]; then
		xcrun simctl shutdown "$udid"
		touch "$log.parked"
		echo "shut down for the cache: $(du -sh "$HOME/Library/Developer/CoreSimulator/Devices/$udid" | cut -f1) device"
	fi
	;;
*)
	echo "usage: ci-sim.sh key|boot|wait|park" >&2
	exit 2
	;;
esac
