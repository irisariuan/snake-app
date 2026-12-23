#!/bin/sh
# App Store Connect refuses Shortcuts texts that name an Apple product
# (ITMS-90626 "Invalid Siri Support - App Intent description ... cannot
# contain 'iphone'", seen on the first TestFlight upload). Apple does not
# publish the list of words; these are the ones developers report.
# Fails when a line of a file with app intents (App/Intents.swift, and
# Shared/WidgetIntents.swift, WidgetViews/Controls.swift and
# Focus/FocusFilter.swift for what is outside the app) that is not a
# comment has one.
# i18n/phrases.py --check looks for them in the translations.
#
#   sh scripts/check-intents.sh
set -eu
cd "$(dirname "$0")/.."
for f in App/Intents.swift Shared/WidgetIntents.swift WidgetViews/Controls.swift Focus/FocusFilter.swift; do
	[ -f "$f" ] || { echo "$f is gone: point this check at the App Intents" >&2; exit 1; }
	if grep -nvE '^[[:space:]]*//' "$f" | grep -iwE 'iphones?|ipads?|ipods?|ipados|ios|macs?|macos|macbooks?|imacs?|apple|siri|airpods?|homepods?|watchos' >&2; then
		echo "$f names an Apple product in a Shortcuts text: Apple refuses the upload (ITMS-90626)" >&2
		exit 1
	fi
done
