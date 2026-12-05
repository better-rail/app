#!/usr/bin/env bash
# Builds the release-like `benchmark` app and the macrobenchmarks, runs them on one device and summarises the traces.
#
#   ANDROID_SERIAL=<serial> apps/android/macrobenchmark/perf/run.sh <label> [startup|journeys|all] [none,partial] [iterations]
#
# Raw output (benchmarkData.json, Perfetto traces, instrumentation log) lands in .context/perf/raw/<label>/<suite>/,
# with summary.md / summary.json next to it. Needs a Python venv with `perfetto` at .context/perf/venv (created if missing).
set -euo pipefail

LABEL=${1:?label, e.g. baseline}
SUITE=${2:-all}
COMPILATION=${3:-none,partial}
ITERATIONS=${4:-}
: "${ANDROID_SERIAL:?set ANDROID_SERIAL to the device serial}"
export ANDROID_SERIAL

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
ANDROID_DIR=$ROOT/apps/android
OUT=$ROOT/.context/perf/raw/$LABEL
VENV=$ROOT/.context/perf/venv
DEVICE_OUT=/storage/emulated/0/Android/media/com.betterrail.macrobenchmark
# The app needs JDK 21 (README); a different default JAVA_HOME would start a second Gradle daemon
export JAVA_HOME=${BR_JAVA_HOME:-/opt/homebrew/opt/openjdk@21}

[ -x "$VENV/bin/python" ] || { python3 -m venv "$VENV" && "$VENV/bin/pip" install -q perfetto; }

(cd "$ANDROID_DIR" && ./gradlew -q :app:assembleBenchmark :macrobenchmark:assembleBenchmark)
adb install -r "$ANDROID_DIR/app/build/outputs/apk/benchmark/app-benchmark.apk" >/dev/null
adb install -r -t "$ANDROID_DIR/macrobenchmark/build/outputs/apk/benchmark/macrobenchmark-benchmark.apk" >/dev/null
# Debug builds of the app go silent with this; the benchmark build ignores it, but other installed debug builds don't
adb shell setprop debug.betterrail.quiet 1

run() {
  local class=$1 dir=$OUT/$2
  mkdir -p "$dir"
  adb shell "rm -rf $DEVICE_OUT/*" || true
  local args=(-e class "com.betterrail.macrobenchmark.$class" -e br.compilation "$COMPILATION")
  [ -n "$ITERATIONS" ] && args+=(-e br.iterations "$ITERATIONS")
  echo "== $class ($COMPILATION) → $dir"
  adb shell am instrument -w "${args[@]}" com.betterrail.macrobenchmark/androidx.test.runner.AndroidJUnitRunner | tee "$dir/instrumentation.txt" | grep -E "^(OK|FAILURES|Tests run|Error)" || true
  adb pull "$DEVICE_OUT/." "$dir/" >/dev/null
  adb shell dumpsys package com.betterrail.composebench | grep -A3 "Dexopt state" > "$dir/dexopt-after.txt" || true
  "$VENV/bin/python" "$ROOT/apps/android/macrobenchmark/perf/analyze.py" "$dir" > "$dir/summary.md"
  echo "   summary: $dir/summary.md"
}

case $SUITE in
  startup) run StartupBenchmark startup ;;
  journeys) run JourneyBenchmarks journeys ;;
  all) run StartupBenchmark startup; run JourneyBenchmarks journeys ;;
  *) echo "unknown suite $SUITE"; exit 1 ;;
esac
