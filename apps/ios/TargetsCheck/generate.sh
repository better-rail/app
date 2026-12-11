#!/usr/bin/env bash
# Generates TargetsCheck.xcodeproj plus the watch app icon (apple-targets builds it at prebuild; it isn't in git).
set -euo pipefail
cd "$(dirname "$0")"

icon=Generated/WatchIcon.xcassets/AppIcon.appiconset
mkdir -p "$icon"
cp ../../mobile/assets/icons/ios-icon-light.png "$icon/icon-1024.png"
cat > Generated/WatchIcon.xcassets/Contents.json <<'JSON'
{ "info" : { "author" : "xcode", "version" : 1 } }
JSON
cat > "$icon/Contents.json" <<'JSON'
{
  "images" : [ { "filename" : "icon-1024.png", "idiom" : "universal", "platform" : "watchos", "size" : "1024x1024" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

xcodegen generate --quiet
