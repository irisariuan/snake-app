#!/bin/sh
# Temporary: the real app with the probe and sample data, under its own
# bundle id (com.ariuan.snake.lab), so the person's Snake settings and
# window state are not read or changed. Run from a copy of mac/.
#   sh mac-real.sh <copy of mac> <output folder>
set -u
cd "$1" || exit 1
out=$2
sed -i '' 's/<string>com.ariuan.snake<\/string>/<string>com.ariuan.snake.lab<\/string>/' Support/Info.plist
SWIFT_BUILD=1 sh scripts/bundle.sh "$out" > "$out.log" 2>&1 || { tail -40 "$out.log"; exit 1; }
for w in 760 780 864 1065; do for e in 0; do
  rm -rf ~/Library/"Saved Application State"/com.ariuan.snake.lab.savedState
  defaults delete com.ariuan.snake.lab >/dev/null 2>&1 || true
  echo "=== RUN real LAB_W=$w LAB_EDGE=$e"
  SNAKE_DEMO=1 SNAKE_PAGE=activity SNAKE_LAB=1 LAB_W=$w LAB_EDGE=$e "$out/Snake.app/Contents/MacOS/Snake" 2>&1 &
  pid=$!
  ( sleep 25; kill -9 $pid 2>/dev/null ) &
  killer=$!
  wait $pid 2>/dev/null
  kill $killer 2>/dev/null
  echo "=== END"
done; done
