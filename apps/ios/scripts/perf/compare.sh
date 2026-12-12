#!/bin/bash
# Runs measure.py on two Release builds that share a bundle id, in alternating blocks so host load drifts hit both.
# Each block reinstalls the app cleanly, picks the stations and does one warm-up run, which isn't kept.
# Usage (inside `slot.sh sim`): compare.sh <out-dir> <blocks> <runs-per-block> <label>=<app> <label>=<app>
set -euo pipefail
out=$1 blocks=$2 runs=$3
shift 3
here=$(cd "$(dirname "$0")" && pwd)
udid=${SIM_UDID:-8789FDEC-AAA9-498E-A7FD-59028DA83B5F}
mkdir -p "$out/warmup"
for block in $(seq 1 "$blocks"); do
  for pair in "$@"; do
    label=${pair%%=*} app=${pair#*=}
    echo "== block $block: $label"
    xcrun simctl terminate "$udid" il.co.better-rail 2>/dev/null || true
    xcrun simctl uninstall "$udid" il.co.better-rail
    xcrun simctl install "$udid" "$app"
    python3 "$here/measure.py" setup
    sleep 2
    python3 "$here/measure.py" "$label-b$block" 1 "$out/warmup" > /dev/null
    python3 "$here/measure.py" "$label-b$block" "$runs" "$out"
  done
done
