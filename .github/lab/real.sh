#!/bin/sh
# Temporary: the real app with the probe, sample data.
set -u
cd "$(dirname "$0")/../../mac"
SWIFT_BUILD=1 sh scripts/bundle.sh build > /tmp/bundle.log 2>&1 || { tail -40 /tmp/bundle.log; exit 1; }
for w in 780 820 864 900 950 1000; do for e in 0 1; do
  rm -rf ~/Library/"Saved Application State"/com.ariuan.snake.savedState
  defaults delete com.ariuan.snake >/dev/null 2>&1 || true
  echo "=== RUN real LAB_W=$w LAB_EDGE=$e"
  SNAKE_DEMO=1 SNAKE_PAGE=activity SNAKE_LAB=1 LAB_W=$w LAB_EDGE=$e build/Snake.app/Contents/MacOS/Snake 2>&1 &
  pid=$!
  ( sleep 20; kill -9 $pid 2>/dev/null ) &
  killer=$!
  wait $pid 2>/dev/null
  kill $killer 2>/dev/null
  echo "=== END"
done; done
