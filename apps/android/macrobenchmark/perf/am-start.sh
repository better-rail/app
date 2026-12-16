#!/usr/bin/env bash
# `am start -W` launch times (no shader-cache drop, no compilation reset): what a returning user sees.
#
#   ANDROID_SERIAL=<serial> am-start.sh <package> <cold|warm|hot> <iterations> [out.csv]
#
# cold: force-stop first. warm: the process stays, the task is cleared so the activity is recreated.
# hot: HOME, then back to the running activity. Prints one TotalTime/WaitTime row per launch.
# START_ARGS overrides the launch intent (default MAIN/LAUNCHER), e.g. a dev client's URL for the RN app.
set -euo pipefail
PKG=${1:?package}; MODE=${2:?cold|warm|hot}; N=${3:?iterations}; OUT=${4:-/dev/null}
: "${ANDROID_SERIAL:?set ANDROID_SERIAL}"
COMPONENT=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$PKG" | tail -1 | tr -d '\r')
echo "package,mode,iteration,launch_state,total_ms,wait_ms" > "$OUT"
# Bring the app up once so warm/hot have a process
START_ARGS=${START_ARGS:-"-a android.intent.action.MAIN -c android.intent.category.LAUNCHER"}
adb shell "am start -W $START_ARGS -n $COMPONENT" >/dev/null; sleep 8
for i in $(seq 1 "$N"); do
  case $MODE in
    cold) adb shell am force-stop "$PKG"; sleep 2; FLAGS="" ;;
    warm) adb shell input keyevent KEYCODE_HOME; sleep 2; FLAGS="-f 0x10008000" ;; # NEW_TASK | CLEAR_TASK
    hot) adb shell input keyevent KEYCODE_HOME; sleep 2; FLAGS="" ;;
  esac
  R=$(adb shell "am start -W $FLAGS $START_ARGS -n $COMPONENT" | tr -d '\r')
  STATE=$(echo "$R" | awk -F': ' '/LaunchState/{print $2}'); TOTAL=$(echo "$R" | awk -F': ' '/TotalTime/{print $2}'); WAIT=$(echo "$R" | awk -F': ' '/WaitTime/{print $2}')
  echo "$PKG,$MODE,$i,$STATE,$TOTAL,$WAIT" | tee -a "$OUT"
  sleep 4
done
