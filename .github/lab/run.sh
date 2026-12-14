#!/bin/sh
# Temporary lab runner. Each line of the list: env settings for one run.
set -u
cd "$(dirname "$0")"
mkdir -p Lab.app/Contents/MacOS
cat > Lab.app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ariuan.snake.lab</string>
<key>CFBundleExecutable</key><string>Lab</string>
<key>CFBundleName</key><string>Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
P
swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-macos26.0" lab.swift -o Lab.app/Contents/MacOS/Lab || exit 1
codesign -s - -f Lab.app >/dev/null 2>&1 || true
while read -r line; do
  [ -z "$line" ] && continue
  rm -rf ~/Library/"Saved Application State"/com.ariuan.snake.lab.savedState
  defaults delete com.ariuan.snake.lab >/dev/null 2>&1 || true
  echo "=== RUN $line"
  env $line Lab.app/Contents/MacOS/Lab 2>&1 &
  pid=$!
  ( sleep 15; kill -9 $pid 2>/dev/null ) &
  killer=$!
  wait $pid 2>/dev/null
  kill $killer 2>/dev/null
  echo "=== END"
done < "${1:-runs.txt}"
