# TargetsCheck: the Apple targets inside the native app

The phase 1 "early target check" from `../MIGRATION_PLAN.md`. This host builds the native app (`../App` and
`BetterRailKit`) with the shipping identifiers: `il.co.better-rail`, the App Group, the keychain group, associated
domains, the URL schemes, `aps-environment` and the Info.plist keys. It embeds the five targets compiled in place from
`apps/mobile/targets` (nothing is copied), using their shipping Info.plists and entitlements. Deployment targets are
iOS 26 and watchOS 26. The simulator build is signed ad hoc. Don't edit the targets from here: `apps/mobile/targets` is
the shipping copy.

## Run

From `apps/ios`:

```sh
TargetsCheck/generate.sh   # writes the watch icon into Generated/ and runs xcodegen
scripts/slot.sh build -- xcodebuild -project TargetsCheck/TargetsCheck.xcodeproj -scheme TargetsCheck \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath TargetsCheck/.build/DerivedData build
```

`CURRENT_PROJECT_VERSION` is deliberately 42, so a bundle that hard-codes its build number shows up. In a simulator
build the entitlements live in each binary's `__TEXT,__entitlements` section, not in the signature, so
`codesign -d --entitlements` prints an empty dict. Read them with:

```sh
otool -X -s __TEXT __entitlements <binary> | sed 's/^[0-9a-f]*[[:space:]]*//' | xxd -r -p | plutil -p -
```

## Verified (Xcode 27.1, BR-Test iOS 27.1, 2026-12-11)

- **Build.** The build succeeds and every target compiles unchanged. The warnings all come from target sources:
  `UIScreen.main` (deprecated in iOS 26), `Activity.end(using:)`, a non-exhaustive `switch activity.activityState`
  (`Activity.swift:158`), and two Sendable captures in the watch view models. In Swift 6 mode, the last two become
  errors.
- **Layout.** `BetterRail.app/PlugIns/{BetterRailWidget,StationIntent,BetterRailNotificationService}.appex` and
  `BetterRail.app/Watch/BetterRailWatch.app/PlugIns/BetterRailWidgetWatch.appex`. Every bundle id matches the plan.
- **Entitlements.** Each of the six bundles has the App Group. The app also has
  `keychain-access-groups = UE6BVYPPFX.group.il.co.better-rail`, `aps-environment = development` and both associated
  domains.
- **App Info.plist.** It has the URL schemes, `NSUserActivityTypes [RouteIntent, il.co.better-rail.expo.index_route]`,
  Live Activities and FrequentUpdates, the background modes, `NSAlarmKitUsageDescription` and the localizations.
- **Intent definition.** The compiled `Route.intentdefinition` (`Base.lproj` plus `Intents.intentdefinition`) and the
  he/ar/ru `Route.strings` are in the app, the widget, StationIntent and the watch widget.
- **Watch app.** It has `WKApplication`, `WKCompanionAppBundleIdentifier = il.co.better-rail` and
  `CFBundleIconName = AppIcon`. `Assets.car` holds the 1024 px watch AppIcon.
- **Runtime.** The app launches, and the Better Rail widget can be added. It renders live data
  (`screenshots/1-widget-on-home-screen.png`). **Edit Widget** shows the Origin and Destination parameters with
  StationIntent defaults (`screenshots/2-edit-widget-parameters.png`), and the origin picker lists every station.
  Choosing Tel Aviv - Savidor reloads the placed widget with the new route (`screenshots/4-widget-after-edit.png`).
  `widget://route?originId=4600&destinationId=680&family=small` opens the app (`screenshots/3-widget-url-opens-app.png`).
  The watch, the Live Activity and AlarmKit were not run.

## What Phase 5 must fix

| Problem                                                                                                                                                                                                                                                                                                                                            | Fix                                                                                                                                        |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `CFBundleVersion` is hard-coded to `1` in the widget, intent, notification-service and watch-widget Info.plists. With `GENERATE_INFOPLIST_FILE=YES` (as apple-targets and this host set it) the build number wins (42 everywhere). With a plain `INFOPLIST_FILE` the extensions ship `1` and the app ships 42, which App Store validation rejects. | Use `$(CURRENT_PROJECT_VERSION)` in the moved plists, or keep `GENERATE_INFOPLIST_FILE=YES`.                                               |
| XcodeGen's iOS target preset sets `TARGETED_DEVICE_FAMILY = "1,2"` on each target, which overrides a project-level `"1"`. `../project.yml` has this bug today, so the app ships `UIDeviceFamily [1, 2]` (iPad).                                                                                                                                    | Set `TARGETED_DEVICE_FAMILY: "1"` on each iOS target, as here.                                                                             |
| The watch Info.plist lists `UIAppFonts` Heebo-{Regular,Bold,Medium}.otf, but no font is bundled (the RN build has the same gap). `Font.custom("Heebo")` falls back to the system font.                                                                                                                                                             | Bundle the fonts into the watch app, or drop the key.                                                                                      |
| The watch icon is generated at prebuild (`icon:` in `expo-target.config.js`, gitignored). Without it the watch app has no `CFBundleIconName` (ITMS-90713).                                                                                                                                                                                         | Check in a watchOS AppIcon (single 1024 px universal/watchos entry, as `generate.sh` writes) and set `ASSETCATALOG_COMPILER_APPICON_NAME`. |
| The native app bundles no `alarm_*.caf`. AlarmKit looks for the sounds in the app bundle, including for alarms the notification service moves. There is also no app icon (no `CFBundleIcons`), and only the English `NSAlarmKitUsageDescription`.                                                                                                  | Add `ios-native/sounds/alarm_*.caf`, `AppIcon.icon` and an `InfoPlist.xcstrings` to the app.                                               |
| The app doesn't bundle `stationsData.json` (the kit's `stations.json` replaces it). Every extension still bundles and loads its own copy (`Bundle.main`, `fatalError` if it's missing).                                                                                                                                                            | As planned: move the station loading to `BetterRailKit`.                                                                                   |
| The app doesn't compile `Route.intentdefinition` on its own. Here a script phase does it, as `withAppNativeModule.js` does for RN.                                                                                                                                                                                                                 | Keep the definition (with he/ar/ru `Route.strings`) in the app target, next to the shared `RouteIntent.swift`.                             |
| Privacy declarations sit in Info.plist, where they are ignored. StationIntent's is even nested under `NSExtension`. The notification service has none. Leftovers: `RCTNewArchEnabled` and an empty `LSApplicationCategoryType`.                                                                                                                    | Add a `PrivacyInfo.xcprivacy` per target (as planned) and drop the RN keys.                                                                |
| The watch app needs Xcode's "Embed Watch Content" placement under `Watch/`.                                                                                                                                                                                                                                                                        | Embed it as this host does: `copy: {destination: productsDirectory, subpath: $(CONTENTS_FOLDER_PATH)/Watch}`.                              |
