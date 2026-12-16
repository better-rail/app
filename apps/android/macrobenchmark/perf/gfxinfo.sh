#!/usr/bin/env bash
# `dumpsys gfxinfo` frame stats for the route list scroll and list → details → back, for any build (the RN app too).
#
#   ANDROID_SERIAL=<serial> gfxinfo.sh <native|rn> <iterations> <out dir>
#
# native: a fresh benchmark-app process opened on the benchmark route by link. rn: the RN dev client is opened on its
# Metro bundle and Find is tapped on whatever route its planner already has (nothing is written to it); the RN-only
# taps below assume the Saturday-night state seen on 2026-12-05 (alert, then "next day").
# Fixed points of a 1080x2340 screen; swipes run in the middle of the list, clear of the hour index bar.
set -euo pipefail
KIND=${1:?native|rn}; N=${2:?iterations}; OUT=${3:?out dir}
: "${ANDROID_SERIAL:?set ANDROID_SERIAL}"
mkdir -p "$OUT"
SUNDAY=$(TZ=Asia/Jerusalem python3 -c 'import datetime as d; t=d.date.today(); print(t + d.timedelta(days=(6 - t.weekday()) % 7 or 7))')
summary() { grep -E "Total frames rendered|Janky frames:|50th percentile|90th percentile|95th percentile|99th percentile" "$1" | head -6 | sed 's/^ *//' | tr '\n' ';'; echo; }
for i in $(seq 1 "$N"); do
  if [ "$KIND" = native ]; then
    PKG=com.betterrail.composebench
    adb shell am force-stop $PKG; sleep 2
    adb shell "am start -W -a android.intent.action.VIEW -d 'https://better-rail.co.il/routes/3700/2300?date=$SUNDAY&time=06:00' -n $PKG/com.betterrail.MainActivity" >/dev/null
    sleep 5
  else
    PKG=com.betterrail
    adb shell am force-stop $PKG; sleep 2
    adb shell "am start -W -a android.intent.action.VIEW -d 'exp+better-rail://expo-development-client/?url=http%3A%2F%2Flocalhost%3A8081' -n $PKG/.MainActivity" >/dev/null
    sleep 30
    adb shell input tap 540 1927   # Find
    sleep 8
    # On a Saturday night the RN list opens with a "no trains at this hour" alert and only the evening's trains:
    # dismiss it and load the next day (Sunday), then go back to the top
    adb shell input tap 540 1462; sleep 2
    for _ in 1 2; do adb shell input swipe 540 1800 540 700 120; sleep 1; done
    adb shell input tap 540 2008; sleep 6
    for _ in 1 2 3; do adb shell input swipe 540 700 540 1800 120; sleep 1; done
  fi
  adb shell dumpsys gfxinfo $PKG reset >/dev/null
  for _ in 1 2 3 4 5 6; do adb shell input swipe 540 1800 540 700 120; sleep 0.8; done
  for _ in 1 2 3 4 5 6 7 8; do adb shell input swipe 540 700 540 1800 120; sleep 0.8; done
  sleep 1
  adb shell dumpsys gfxinfo $PKG > "$OUT/$KIND-scroll-$i.txt"
  echo -n "$KIND scroll $i: "; summary "$OUT/$KIND-scroll-$i.txt"
  adb shell dumpsys gfxinfo $PKG reset >/dev/null
  adb shell input tap 540 1053; sleep 3; adb shell input keyevent KEYCODE_BACK; sleep 3
  adb shell dumpsys gfxinfo $PKG > "$OUT/$KIND-details-$i.txt"
  echo -n "$KIND details $i: "; summary "$OUT/$KIND-details-$i.txt"
done
