# Better Rail — native iOS (SwiftUI)

The SwiftUI rewrite of the React Native app's iOS build; see `MIGRATION_PLAN.md`. `apps/mobile` stays the source of
truth for data, strings and theme tokens. Xcode 27.1, iOS 26 / watchOS 26, Swift 6 language mode.

## Layout

- `Packages/BetterRailKit`: the shared Swift package. `BetterRailKit` is Foundation only (iOS, watchOS, macOS) and holds
  models, stations, the API client and logic; `BetterRailActivity` (ActivityKit), `BetterRailAlarm` (AlarmKit),
  `BetterRailUI` (SwiftUI theme and shared views) and `LegacyImport` (RN data import) sit on top. `BetterRailTracks`
  (Foundation only, app only) routes on the OpenStreetMap track network from `packages/railways`. Each file's doc
  comment names the RN source it mirrors.
- `App/`: the SwiftUI app.
- `Targets/`: the Apple targets moved from `apps/mobile/targets` onto the kit: `widget` (home-screen widget, Live
  Activity, Dynamic Island), `notification-service`, `watch`, `watch-widget`, and `route-intent` (the widgets'
  configuration intent, compiled into the app, the widget and the watch widget). Each keeps its shipping bundle id in Release; Debug builds use `il.co.better-rail.native.*` and
  `group.il.co.better-rail.native`, next to the RN app. The widget's own strings are in its `Localizable.xcstrings`.
  Until the native app ships, `apps/mobile/targets` stays the shipping copy: port a fix to both.
- `project.yml`: XcodeGen spec. The `.xcodeproj` is gitignored.
- `scripts/generate.ts`: generator; `scripts/slot.sh`: the build queue.

## Widget configuration

The iOS and watch widgets are configured with `RouteConfigurationIntent` (`Targets/route-intent`). It replaces the
SiriKit `RouteIntent` of the RN app and the first native builds. The system converts a placed widget's stored
`RouteIntent` by class name and parameter names, each time it reads it and until the rider edits the widget. So don't
rename `intentClassName`, `origin`, `destination`, `label` or the widget kind: placed widgets would lose their stations.
Neither `Route.intentdefinition` nor the old `StationIntent` extension is needed for that.

Right after an update the system may not have read the new build's App Intents yet, and then it can't load a widget's
stations. `RouteWidgetReload` and `lostItsStation` cover that, so the widget doesn't show the default route or stale
trains.

To test a change to it, place and configure widgets with an older build, then install the new one over it several
times, going back to the older build in between: whether a reload comes too early varies.

## Siri

`App/Intents` holds the App Intents Siri AI calls as tools (iOS 27.3+, built with Xcode 27.3): station, saved-route
and train entities, Get Train Times, Track Train Ride and Stop Tracking Train Ride, plus a `train-trips` app skill in
`Skills.skillsbundle`. Saved routes and stations are indexed in Spotlight, which is how Siri finds them. Siri AI doesn't
speak Hebrew, Arabic or Russian yet, so `BetterRailShortcuts` keeps fixed phrases for classic Siri.
Route searches in the app and widget taps are donated as Get Train Times (`RouteIntentDonation`), plus the widget's
`RouteConfigurationIntent`, so iOS can suggest the widget with that route.

- Strings: `App/Intents/Localizable.xcstrings` and `AppShortcuts.xcstrings`, edited by hand. Descriptions Siri's model
  reads stay English only.
- After changing an intent: build, then `xcrun sirimetadataanalyzer <BetterRail.app>` and fix what it reports.
- `Tests/SiriEvaluations` (scheme `BetterRailSiriTests`) drives real Siri: an iPhone on iOS 27.3+ with Apple
  Intelligence on, unlocked; simulators aren't supported.

## Generate

Run from the repo root after changing a source below. Output is checked in and marked as generated; don't edit it.

```sh
bun apps/ios/scripts/generate.ts
```

| Source                                                                                                         | Output                                                                                                                                                                                                                                                                                                                                                                                                                          |
| -------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `packages/catalogue`, `packages/railways` (the railway catalogue: build it first)                         | `BetterRailKit/Resources/{stations,lines,catalogue-manifest}.json`, `BetterRailTracks/Resources`: the catalogue the app ships and then keeps up to date from the server (`packages/catalogue/README.md`)                                                                                                                                                                                                                        |
| `apps/mobile/src/i18n/{en,he,ar,ru}.json`                                                                      | `BetterRailUI/Resources/Localizable.xcstrings` (`plan.leaveAt` keys, `%{x}` → `%1$@` in English order, a plural's only placeholder is the count (`%lld`), `one`/`other` → plural variations; `liveAnnounce` dropped; a missing translation ships the English text marked `needs_review`, as RN falls back to English)                                                                                                           |
| `apps/mobile/src/theme/accent-themes.ts` (default, Tel Aviv, Jerusalem, Haifa)                                 | `BetterRailUI/Generated/AccentThemes.swift`                                                                                                                                                                                                                                                                                                                                                                                     |
| `apps/mobile/src/theme/{palette,spacing,timing,themes}.ts`, `components/text/text.tsx` presets                 | `BetterRailUI/Generated/Tokens.swift` (palette, light/dark color roles with `PlatformColor` kept as UIKit system colors, spacing, timing, text presets)                                                                                                                                                                                                                                                                         |
| `apps/mobile/assets/fonts` (Heebo, Suez One, Secular One; `licensed/` when present)                            | `BetterRailUI/Fonts/`, registered at runtime by `BetterRailFonts`; the Tel Aviv theme falls back to Heebo Bold without the licensed fonts                                                                                                                                                                                                                                                                                       |
| `apps/mobile/src/data/island-platforms.ts`                                                                     | `BetterRailKit/Generated/IslandPlatforms.swift`                                                                                                                                                                                                                                                                                                                                                                                 |
| `packages/stations/images` (the stations' photos), `apps/mobile/assets/{important,clock,walking,app-icon}.png` | `BetterRailUI/Resources/Images.xcassets` (`Stations/<image key>`: the JPEGs as RN ships them, one scale; `Glyphs/<name>`: the colored icons, drawn as they are; `Brand/app-icon`). Read them with `StationPhoto` / `StationPhotos`, `Glyph` and `BrandImage`. A widget uses `StationPhotos.widgetImage(for:filling:)`: WidgetKit leaves a widget blank when an image in it has over 4.4 times the widget's own pixels. RN's single-color glyphs are SF Symbols: `tram.fill` (`Image.railwayStation`), `ticket`, `arrow.left`, `chevron.forward`, `checkmark`, `arrow.up.forward.square`. |

Strings only the native app needs go in `scripts/string-overrides/{en,he,ar,ru}.json` (same key paths as the RN files).
An override only fills a key the RN file lacks; an RN value always wins and the generator warns.

Read strings with `BetterRailUI`'s `Localized`, which looks in the package's bundle, so the app and every extension
resolve the same catalog. `Localized.string("routeDetails.carsCount", 3)` passes arguments as text, in the English
placeholder order. `Localized.plural("voucher.booked", count: n)` picks the plural variation. In a right-to-left string
Foundation wraps each interpolated argument in bidi isolates (U+2068 … U+2069). The app declares its languages in
`App/Info.plist` (`CFBundleLocalizations`), since its own bundle has no `.lproj`.

Screens RN doesn't have (the drawn widget guide) keep their strings in `App/Resources/Native.xcstrings`, edited by
hand in all four languages and never generated; read them with `NativeStrings.string(key, …)`, which follows the
app language like `Localized`.

Not generated yet (binary assets, later phases): theme backgrounds and swatches. The app icon (`apps/mobile/assets/icons/AppIcon.icon`) and the alarm sounds
(`ios-native/sounds/alarm_*.caf`) are referenced from `apps/mobile` in place. `App/Resources/InfoPlist.xcstrings`
(`NSAlarmKitUsageDescription`, from `app.config.ts`) and the widget's `Localizable.xcstrings` are edited by hand.

The trains on the trip screen and the buildings of some stations on the service status map are neither generated nor in the
app: it downloads them after it opens (`BetterRailKit/Pictures`, and the Android README's "Train and station pictures").
What each station picture covers of the ground is in `App/Screens/RouteMap/StationModels.swift`.

## Build and test

Every build, test and simulator run goes through `scripts/slot.sh` (below). From `apps/ios`:

```sh
scripts/slot.sh build -- swift test --package-path Packages/BetterRailKit
xcodegen generate
scripts/slot.sh build -- xcodebuild -project BetterRail.xcodeproj -scheme BetterRail \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/DerivedData build
```

The app installs as `il.co.better-rail.native`, next to the RN app.

- Test fixtures live in `Packages/BetterRailKit/Tests/<Target>Tests/Fixtures/` (copied into the test bundle; read them
  with `Fixture.data("name")`).
- Fixtures shared with the RN tests (inputs and expected outputs, so the two implementations can't drift) live in
  `apps/mobile/test/fixtures/*.json`, which the bun tests import. The generator copies them verbatim into
  `BetterRailKitTests/Fixtures/shared/` (checked in; read them with `Fixture.shared("name", as:)`), since SwiftPM
  resources can't reach outside the package and a symlink isn't copied reliably. Edit the RN file, then run the
  generator: `SharedFixturesTests` fails while a copy is stale. Package resources go in `Sources/<Target>/Resources/` and load through `Bundle.module`;
  declare them in `Package.swift`.
- The `live-activity-*.json` fixtures in `BetterRailActivityTests` are the APNs bodies apps/api posts, captured from its
  own builders. After changing `devices/auto-start.ts`, `rides/notify.ts` or `push/apns.ts`, regenerate them from the
  repo root with `bun apps/ios/scripts/live-activity-fixtures.ts` and run the tests.
- Code that needs ActivityKit or AlarmKit goes inside `#if os(iOS) && canImport(…)`. The macOS and watchOS SDKs ship a
  partial ActivityKit, so `canImport` alone isn't enough for `swift test` on the Mac.

## Analytics, feature flags and crash reports

PostHog (EU, posthog-ios) and Sentry (sentry-cocoa, project `better-rail/ios`) start only after the legacy import read
the telemetry opt-out. While it's on, Sentry stays off and PostHog starts opted out: it loads flags, as the RN app does,
but captures nothing. The Sentry DSN is the `SENTRY_DSN` build setting in `project.yml`.
The PostHog key comes from `EXPO_PUBLIC_POSTHOG_API_KEY` (the env var RN's EAS build reads), or `POSTHOG_API_KEY` in a
gitignored `Config/Telemetry.local.xcconfig`; without one, nothing is sent and the flags stay unknown. Debug builds send
nothing unless launched with `-TelemetryInDebug YES`, and take flag overrides as `-FeatureFlags "force-app-update=9.0.0;show-train-info-prompt=true"`.
SwiftPM downloads every sentry-cocoa binary target on the first resolve (several hundred MB).

## slot.sh

A machine-wide queue (locks in `/tmp/betterrail-slots`), shared by every worktree, so parallel agents don't overload the
Mac.

```sh
scripts/slot.sh build -- <cmd…>   # xcodebuild, swift build/test: at most 2 at once
scripts/slot.sh sim -- <cmd…>     # simulator runs: 1 at once (also holds a build slot); SIM_UDID is exported
scripts/slot.sh status            # held and queued slots
```

A queued job prints one line and waits. The command's full output goes to `.logs/<time>-<worktree>-<kind>-….log`.
The terminal gets the log path, the exit code (passed through), the duration and a summary: errors and warnings in this
worktree's files, failing tests and test totals, and the last 30 lines on failure. A crashed job releases its slot.
The command runs under a holder process that keeps the locks until the command exits, even if `slot.sh` itself is
killed. A `slot.sh` call inside a job that already holds that kind of slot runs directly (a `sim` job holds a build slot
too). A `sim` call inside a `build` job fails at once, because waiting there could deadlock: run it as its own job.
`sim` jobs use two simulators, `BR-iPhone` and `BR-iPhone-2` (an iPhone 18 Pro on the newest iOS runtime that supports it; the 27.1
runtimes only run the iPhone Duo). It's created and booted on first use and never once per job;
