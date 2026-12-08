#!/usr/bin/env bash
# Memory after the route journey (link → route list → scroll down/up → details → back), `dumpsys meminfo` per run.
#
#   ANDROID_SERIAL=<serial> memory.sh <runs> <out dir> [package]
#
# Uses `input` taps/swipes at fixed points of a 1080x2340 screen; the link is the benchmark route on the next Sunday.
set -euo pipefail
N=${1:?runs}; OUT=${2:?out dir}; PKG=${3:-com.betterrail.composebench}
: "${ANDROID_SERIAL:?set ANDROID_SERIAL}"
mkdir -p "$OUT"
SUNDAY=$(TZ=Asia/Jerusalem python3 -c 'import datetime as d; t=d.date.today(); print(t + d.timedelta(days=(6 - t.weekday()) % 7 or 7))')
LINK="https://better-rail.co.il/routes/3700/2300?date=$SUNDAY&time=06:00"
for i in $(seq 1 "$N"); do
  adb shell am force-stop "$PKG"; sleep 2
  adb shell "am start -W -a android.intent.action.VIEW -d '$LINK' -n $PKG/com.betterrail.MainActivity" >/dev/null
  sleep 5
  for _ in 1 2 3 4 5 6; do adb shell input swipe 540 1800 540 700 120; sleep 0.8; done
  for _ in 1 2 3 4 5 6 7 8; do adb shell input swipe 540 700 540 1800 120; sleep 0.8; done
  sleep 1; adb shell input tap 540 1053; sleep 3; adb shell input keyevent KEYCODE_BACK; sleep 3
  adb shell dumpsys meminfo "$PKG" > "$OUT/meminfo-$i.txt"
  grep -E "TOTAL PSS|Java Heap:|Native Heap:|Graphics:|Code:|TOTAL:" "$OUT/meminfo-$i.txt" | head -6 | tr -s ' ' | tr '\n' ';'; echo
done
