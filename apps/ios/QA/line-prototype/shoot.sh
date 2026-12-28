#!/usr/bin/env bash
# Screenshots of the prototype, from apps/ios after a build: scripts/slot.sh sim -- bash QA/line-prototype/shoot.sh <out dir>
out=${1:?output directory}
xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
xcrun simctl install "$SIM_UDID" "$PWD/.build/DerivedData/Build/Products/Debug-iphonesimulator/BetterRail.app"
bun QA/line-prototype/mock.ts & mock=$!
trap 'kill $mock' EXIT
sleep 1
# 1 is the line's page, any other number opens that train's page
for open in 1 236 238; do
  xcrun simctl terminate "$SIM_UDID" il.co.better-rail.native 2>/dev/null
  xcrun simctl launch "$SIM_UDID" il.co.better-rail.native -APIBaseURL http://localhost:8799/api/v1 \
    -AppleLanguages '(he)' -AppleLocale he_IL -lineProto "$open"
  sleep 7
  xcrun simctl openurl "$SIM_UDID" 'betterrail://service-status/line?lineId=2'
  sleep 8
  xcrun simctl io "$SIM_UDID" screenshot "$out/line-$open.png"
done
