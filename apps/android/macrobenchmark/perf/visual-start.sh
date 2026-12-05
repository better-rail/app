#!/usr/bin/env bash
# Cold start to a visually complete screen, from a screen recording (works for any app, debuggable or not).
#
#   ANDROID_SERIAL=<serial> visual-start.sh <package> <iterations> <out dir> [seconds to record]
#
# START_ARGS overrides the launch intent as in am-start.sh. Each video is analysed by visual_start.py:
# launch = first frame that differs from the home screen; complete = the frame after which the screen stays as it ends.
set -euo pipefail
PKG=${1:?package}; N=${2:?iterations}; OUT=${3:?out dir}; SECS=${4:-8}
: "${ANDROID_SERIAL:?set ANDROID_SERIAL}"
mkdir -p "$OUT"
COMPONENT=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$PKG" | tail -1 | tr -d '\r')
START_ARGS=${START_ARGS:-"-a android.intent.action.MAIN -c android.intent.category.LAUNCHER"}
for i in $(seq 1 "$N"); do
  adb shell am force-stop "$PKG"
  adb shell input keyevent KEYCODE_HOME
  sleep 2
  adb shell "screenrecord --time-limit $SECS --bit-rate 8000000 /sdcard/visual-start.mp4" &
  REC=$!
  sleep 1.5
  adb shell "am start $START_ARGS -n $COMPONENT" >/dev/null
  wait $REC || true
  adb pull /sdcard/visual-start.mp4 "$OUT/$PKG-cold-$i.mp4" >/dev/null
done
adb shell rm -f /sdcard/visual-start.mp4
python3 "$(dirname "$0")/visual_start.py" "$OUT"/"$PKG"-cold-*.mp4
