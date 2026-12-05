#!/usr/bin/env bash
# Records the app's Baseline Profile and Startup Profile on a device and copies them into the app's sources.
#
#   ANDROID_SERIAL=<serial> apps/android/macrobenchmark/perf/generate-profile.sh
#
# Installs the non-minified `profileCapture` build (package com.betterrail.composebench, like the benchmark build) and
# runs BaselineProfileGenerator with `am instrument`. Gradle's connected-test tasks are avoided on purpose: they
# uninstall what they installed. Needs Android 13+ (unrooted profile collection).
set -euo pipefail
: "${ANDROID_SERIAL:?set ANDROID_SERIAL to the device serial}"
export ANDROID_SERIAL

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
ANDROID_DIR=$ROOT/apps/android
OUT=$ROOT/.context/perf/raw/profile-generation
DEST=$ANDROID_DIR/app/src/main/generated/baselineProfiles
DEVICE_OUT=/storage/emulated/0/Android/media/com.betterrail.macrobenchmark
export JAVA_HOME=${BR_JAVA_HOME:-/opt/homebrew/opt/openjdk@21}

(cd "$ANDROID_DIR" && ./gradlew -q :app:assembleProfileCapture :macrobenchmark:assembleProfileCapture)
adb install -r "$ANDROID_DIR/app/build/outputs/apk/profileCapture/app-profileCapture.apk" >/dev/null
adb install -r -t "$ANDROID_DIR/macrobenchmark/build/outputs/apk/profileCapture/macrobenchmark-profileCapture.apk" >/dev/null
adb shell setprop debug.betterrail.quiet 1

mkdir -p "$OUT" "$DEST"
adb shell "rm -rf $DEVICE_OUT/*" || true
adb shell am instrument -w -e class com.betterrail.macrobenchmark.BaselineProfileGenerator \
  com.betterrail.macrobenchmark/androidx.test.runner.AndroidJUnitRunner | tee "$OUT/instrumentation.txt"
grep -q "^OK" "$OUT/instrumentation.txt" || { echo "generation failed"; exit 1; }
adb pull "$DEVICE_OUT/." "$OUT/" >/dev/null

# Every test's rules (the launch's included) in one Baseline Profile; the launch's rules alone as the Startup Profile.
# awk 1, not cat: the generated files have no final newline, and cat would join two rules into one broken line.
awk 1 "$OUT"/BaselineProfileGenerator_*-prof.txt | LC_ALL=C sort -u > "$DEST/baseline-prof.txt"
awk 1 "$OUT"/BaselineProfileGenerator_startup-startup-prof.txt | LC_ALL=C sort -u > "$DEST/startup-prof.txt"
wc -l "$DEST"/*.txt
# The benchmark build replaces the capture build again
(cd "$ANDROID_DIR" && ./gradlew -q :app:assembleBenchmark)
adb install -r "$ANDROID_DIR/app/build/outputs/apk/benchmark/app-benchmark.apk" >/dev/null
