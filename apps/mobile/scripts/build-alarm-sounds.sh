#!/usr/bin/env bash
# Packages the arrival alarm sounds from their source WAVs (alarm_<id>.wav). Needs macOS (afconvert) and ffmpeg.
#   bash scripts/build-alarm-sounds.sh <dir with the source WAVs>
#
# Android (android-native/res/raw): AAC in .m4a. The build stores raw audio uncompressed, so WAVs would add
# megabytes to the app. The ringing service loops or repeats them itself.
# iOS (ios-native/sounds): AlarmKit plays a custom sound once and only takes one under 30 seconds, so the
# looping sounds are repeated into the file, up to MAX_SECONDS. It reads only PCM, IMA4, µLaw or aLaw, so
# mono IMA4 CAF keeps the app small.
set -euo pipefail

SRC="${1:?source directory}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID="$ROOT/android-native/res/raw"
IOS="$ROOT/ios-native/sounds"
MAX_SECONDS=29
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$ANDROID" "$IOS"

# id:mode — loop repeats while it fits, once plays the file as is (cancan's file holds its two phrases).
# Keep in sync with ARRIVAL_ALARM_RINGTONES (src/utils/arrival-alarm-sounds.ts) and ArrivalAlarmSound.kt.
for entry in road:loop wedding:loop sleepy:loop snooze:once morning:once cancan:once squeaky:once; do
  id="${entry%%:*}" mode="${entry##*:}"
  wav="$SRC/alarm_$id.wav"

  rm -f "$ANDROID/alarm_$id".*
  afconvert -f m4af -d aac -b 128000 "$wav" "$ANDROID/alarm_$id.m4a"

  duration=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$wav")
  repeats=1
  if [ "$mode" = loop ]; then repeats=$(awk -v d="$duration" -v m="$MAX_SECONDS" 'BEGIN { r = int(m / d); print (r < 1 ? 1 : r) }'); fi
  if awk -v d="$duration" -v r="$repeats" -v m=30 'BEGIN { exit !(d * r >= m) }'; then
    echo "alarm_$id would run ${duration}s x $repeats, over AlarmKit's 30 seconds" >&2
    exit 1
  fi

  ffmpeg -v error -y -stream_loop $((repeats - 1)) -i "$wav" -ac 1 -ar 44100 -c:a pcm_s16le "$TMP/alarm_$id.wav"
  afconvert -f caff -d ima4 "$TMP/alarm_$id.wav" "$IOS/alarm_$id.caf"
  echo "alarm_$id: ${duration}s x $repeats"
done
