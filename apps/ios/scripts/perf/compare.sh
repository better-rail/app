#!/bin/bash
# Runs measure.py on two Release builds that share a bundle id, in alternating blocks so host load drifts hit both.
# Each block reinstalls the app cleanly, picks the stations and does one warm-up run, which isn't kept.
# Usage (inside `slot.sh sim`): compare.sh <out-dir> <blocks> <runs-per-block> <label>=<app> <label>=<app>
set -euo pipefail
out=$1 blocks=$2 runs=$3
shift 3
here=$(cd "$(dirname "$0")" && pwd)
udid=${SIM_UDID:?run inside slot.sh sim}
mkdir -p "$out/warmup"
for block in $(seq 1 "$blocks"); do
  for pair in "$@"; do
    label=${pair%%=*} app=${pair#*=}
    # A busy host skews both apps; wait (up to 10 minutes) for the 1-minute load average to drop under MAX_LOAD
    for _ in $(seq 1 60); do
      load=$(sysctl -n vm.loadavg | awk '{print $2}')
      awk -v l="$load" -v m="${MAX_LOAD:-30}" 'BEGIN { exit !(l > m) }' || break
      echo "load $load, waiting"
      sleep 10
    done
    echo "== block $block: $label (load $(sysctl -n vm.loadavg | awk '{print $2}'))"
    xcrun simctl terminate "$udid" il.co.better-rail 2>/dev/null || true
    xcrun simctl uninstall "$udid" il.co.better-rail
    xcrun simctl install "$udid" "$app"
    python3 "$here/measure.py" setup
    sleep 2
    python3 "$here/measure.py" "$label-b$block" 1 "$out/warmup" > /dev/null
    python3 "$here/measure.py" "$label-b$block" "$runs" "$out"
  done
done
