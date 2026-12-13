#!/bin/sh
# Runs ./gradlew with the given tasks. When it fails before building
# (Gradle could not get a plugin or library from a repository), it
# tries once more with --refresh-dependencies and prints what the
# repositories answered, so the cause shows in the log.
# Usage (from android/): sh scripts/gradle.sh <tasks...>
set -u
./gradlew --no-daemon --stacktrace "$@" > /tmp/gradle-1.log 2>&1
rc=$?
cat /tmp/gradle-1.log
[ "$rc" = 0 ] && exit 0
grep -q "was not found in any of the following sources\|Could not resolve\|Could not GET\|Could not HEAD" /tmp/gradle-1.log || exit "$rc"
echo "== Gradle could not get something from a repository; once more, with what each repository answered"
./gradlew --no-daemon --info --refresh-dependencies "$@" > /tmp/gradle-2.log 2>&1
rc=$?
grep -iE "HTTP/|status code|Could not (GET|HEAD)|429|Too Many|Resource missing|timed out|SSL|refused" /tmp/gradle-2.log | head -60
tail -40 /tmp/gradle-2.log
exit "$rc"
