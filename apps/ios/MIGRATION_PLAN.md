# Better Rail iOS: React Native → native SwiftUI

Draft, 2026-12-11. The iOS counterpart of the `apps/android` rewrite. The same rules apply: `apps/mobile` stays the source
of truth for data, strings and theme tokens; the design stays the same and only the primitives change; the native app
installs as an in-place upgrade over the RN app.

## Goals and non-goals

- **Goal:** a SwiftUI app in `apps/ios` that ships under `il.co.better-rail`. It takes over every user's favorites,
  settings, rides, alarms, placed widgets, watch app and push registrations without anyone noticing.
- **Goal:** one shared Swift data layer, `BetterRailKit`, used by the app and every extension. It replaces the
  `RNBetterRail` bridge and the five hand-maintained copies of the station, route and intent models.
- **Goal:** iOS 26 idioms where they fit: Liquid Glass, `@Observable`, Swift 6 concurrency, swift-testing, StoreKit 2,
  `.sensoryFeedback`.
- **Non-goal:** a redesign. Layout, copy, colors, fonts, motion and flows match the RN app screen for screen.
- **Non-goal:** server changes. Every push payload, endpoint and APNs topic stays as it is.

## Identifiers that must not change

| Item                           | Value                                                                                                                                                                                                                                                                                                                                                         |
| ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Team                           | `UE6BVYPPFX`                                                                                                                                                                                                                                                                                                                                                  |
| App                            | `il.co.better-rail` (iPhone only, `UIDeviceFamily = 1`, as `supportsTablet: false` today)                                                                                                                                                                                                                                                                     |
| Widget extension               | `il.co.better-rail.BetterRailWidget` (kind `"BetterRailWidget"`, legacy `IntentConfiguration` with `RouteIntent`)                                                                                                                                                                                                                                             |
| Intents extension              | `il.co.better-rail.StationIntent` (SiriKit `RouteIntent` options and defaults)                                                                                                                                                                                                                                                                                |
| Notification service extension | `il.co.better-rail.NotificationService`                                                                                                                                                                                                                                                                                                                       |
| Watch app / watch widget       | `il.co.better-rail.watchkitapp`, `il.co.better-rail.watchkitapp.BetterRailWidget` (kind `"BetterRailWidget"`)                                                                                                                                                                                                                                                 |
| App Group                      | `group.il.co.better-rail` (all six targets)                                                                                                                                                                                                                                                                                                                   |
| Keychain group                 | `$(AppIdentifierPrefix)group.il.co.better-rail`, first in the list so it stays the default group                                                                                                                                                                                                                                                              |
| Live Activity                  | `BetterRailActivityAttributes`: same type name and attribute JSON (including `orignStation`, string times, `scheduleId`). `apps/api` builds push-to-start and update payloads against it: `attributes.activityStartDate` is seconds since 2001, while `aps.timestamp` and `stale-date` are Unix seconds                                                       |
| AlarmKit metadata              | `ArrivalAlarmMetadata { rideId }`                                                                                                                                                                                                                                                                                                                             |
| APNs                           | `aps-environment` per variant; topics `il.co.better-rail` and `il.co.better-rail.push-type.liveactivity`                                                                                                                                                                                                                                                      |
| URL schemes                    | `betterrail`, `widget`, `liveactivity` (and every link format `use-deep-linking.ts` accepts)                                                                                                                                                                                                                                                                  |
| Associated domains             | `applinks:` and `activitycontinuation:better-rail.co.il`                                                                                                                                                                                                                                                                                                      |
| `NSUserActivityTypes`          | `RouteIntent`, `il.co.better-rail.expo.index_route` (Handoff)                                                                                                                                                                                                                                                                                                 |
| Quick actions                  | type `favorite-<routeId>`, `userInfo {originId, destinationId}`                                                                                                                                                                                                                                                                                               |
| WatchConnectivity              | application context `{"0": "originId:X,destinationId:Y[,label:L]", …}`; user info from the watch `{favoritesOrder: [routeId]}`                                                                                                                                                                                                                                |
| Info.plist                     | `NSSupportsLiveActivities`, `…FrequentUpdates`, `UIBackgroundModes [fetch, remote-notification]`, `NSAlarmKitUsageDescription` (localized), calendar usage strings, `CFBundleLocalizations` en/he/ar/ru, portrait only, `LSApplicationQueriesSchemes [twitter, instagram]`; plus a `PrivacyInfo.xcprivacy` per target (RN's CocoaPods step generates today's) |
| IAP                            | `better_rail_tip_1` … `better_rail_tip_4` (consumable)                                                                                                                                                                                                                                                                                                        |

Note: the existing "App Intents" target is a SiriKit Intents extension (`StationIntent`). The repo has no `AppIntent`
types yet. The `NextTrainIntent` / `StartRideIntent` prototypes from 2026-09 were never merged.

## Repository layout

```
apps/ios/
  project.yml                  XcodeGen spec (the pattern apps/mobile/tools/apple-preview already uses); .xcodeproj gitignored
  Packages/BetterRailKit/      local Swift package, used by the app and every extension
    Sources/BetterRailKit/     Foundation-only: models, stations, API clients, route/ride logic, stores, App Group access (every target, incl. watch)
    Sources/BetterRailActivity/ ActivityKit: BetterRailActivityAttributes, LiveActivitiesController, token registry (app + widget)
    Sources/BetterRailAlarm/   AlarmKit: ArrivalAlarmScheduler / Store (app + notification service extension)
    Sources/BetterRailUI/      theme tokens, fonts, shared views (station badge, time text, delay pill)
    Sources/LegacyImport/      RN data import (app target only)
    Tests/                     swift-testing, ports of the bun tests
  App/                         SwiftUI app: App, scenes, navigation, feature folders mirroring src/screens
  Targets/
    Widget/                    from apps/mobile/targets/widget (home widget + Live Activity + watch Smart Stack card)
    StationIntent/             from apps/mobile/targets/intent
    NotificationService/       from apps/mobile/targets/notification-service
    Watch/  WatchWidget/       from apps/mobile/targets/watch, watch-widget
  Generated/                   generator output (strings, themes, stations; binaries gitignored)
  scripts/generate.ts          like apps/android/scripts/generate.ts
  Preview/                     replaces apps/mobile/tools/apple-preview (mock timelines, seed/shoot scripts)
```

`BetterRailKit` mirrors the TS module boundaries the way `apps/android/.../data/*` does, with a doc comment naming the
RN source: `RouteLogic.swift` ↔ `search-routes.ts`, `route-list-query.ts`, `route-duration-flags.ts`;
`RideLogic.swift` ↔ `ride-helpers.ts`, `use-ride-progress/utils.ts`; `ArrivalAlarms.swift` ↔ `arrival-alarm.ts`;
`AppLinks.swift` ↔ `use-deep-linking.ts`; and so on. `AGENTS.md` gets a third column: a behavior change lands in all
three apps.

### Generator (`bun apps/ios/scripts/generate.ts`)

| Source                                                                                  | Output                                                                                                                                               |
| --------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| `packages/stations` (+ photos)                                                          | `stations.json` as a `BetterRailKit` resource (one copy for every target, replacing the five `stationsData.json` copies), photos in an asset catalog |
| `apps/mobile/src/i18n/{en,he,ar,ru}.json`                                               | `Localizable.xcstrings` String Catalog: `plan.leaveAt` keys kept, `%{x}` → positional `%1$@`, `one`/`other` → plural variations                      |
| Target `.lproj` strings (widget, intent, watch, Info.plist)                             | merged into per-target catalogs (`InfoPlist.xcstrings`, `Widget.xcstrings`)                                                                          |
| `apps/mobile/src/theme/accent-themes.ts`, `color.ts`, `palette.ts`, spacing, typography | `AccentThemes.swift`, `Palette.swift`, `Metrics.swift`                                                                                               |
| `apps/mobile/src/data/island-platforms.ts`                                              | `IslandPlatforms.swift`                                                                                                                              |
| Heebo, licensed Fontef Tel Aviv fonts, theme art, `AppIcon.icon`                        | app bundle (the build fails without the licensed fonts, as on RN and Android)                                                                        |
| `ios-native/sounds/alarm_*.caf`                                                         | app bundle (AlarmKit and previews look them up in `Bundle.main`)                                                                                     |

Strings that only the native app needs go in `scripts/string-overrides/*.json`, the same mechanism Android uses.

## Phase 1: shared Swift layer and logic port

Nothing in the shipping RN iOS build changes in this phase. `BetterRailKit` is a standalone local package, built and
tested with `swift test` / `xcodebuild test`, so the port can run without touching prebuild, CocoaPods or the targets.

**Models the targets depend on come first**, so moving the targets later (phase 5) is mechanical:

- Stations (generated `stations.json`, the decoding of per-locale names).
- **One route model for the app and the widget** (decided 2026-12-11: align them). Today they differ: the widget's
  `Train` has `orignStation`, string times and `destPlatform`, and its search request sends string station ids and a
  numeric `scheduleType`; the app's (`route-api.ts`) normalizes to `originStationId`, millisecond times and
  `destinationPlatform`, carries cancellations, platform changes and station forecasts, and sends numeric ids,
  `"ByDeparture"` and an optional `viaStation`. The kit uses the app's model and request; the widget and watch switch to
  it. The Live Activity keeps its own wire format, built from the app model by one tested conversion.
- `BetterRailActivityAttributes` and its `ContentState`, with the exact wire format and the 4 KB trimming of
  `routeStations`. Pin it with decode tests against the full envelopes `apps/api` builds (`devices/auto-start.ts`,
  `rides/notify.ts`), including `scheduleId` and `input-push-token`.
- `ArrivalAlarmRecord` (the `arrival-alarm.json` format, `flock` locking) and the AlarmKit scheduler.
- Typed App Group access: suite `group.il.co.better-rail`, keys `defaultRoute`, `favorites`, standard-defaults keys
  `liveActivityRegistrations`, `liveActivityPushToStartToken`.
- API client: `searchTrainForMobile`, PopUpMessages, ride endpoints (`POST /ride`, `PATCH /ride/updateToken`,
  `DELETE /ride`, `PUT/DELETE /ride/alarm`),
  device, fares, vouchers. Configurable base URL (the targets hard-code production today).

The Swift in `apps/mobile/targets` is the starting point for these: lift the newest copies, reconcile the watch drift,
and add tests. Framework-bound adapters stay out of the Foundation-only `BetterRailKit`: the generated `RouteIntent` /
`INStation` (`import Intents`, `@objc(RouteIntent)`) is one file shared by target membership, and `WCSession` lives in
small adapters in the app and the watch app.

**Early target check.** During phase 1, build a signed host (from the apple-preview project, with the real bundle ids)
that uses the targets in place. Inspect embedding, entitlements, versions (the widget plist hard-codes
`CFBundleVersion = 1`), the compiled intent definition and the watch icon, then edit an already-placed widget. The move
itself still happens in phase 5. Done as `TargetsCheck`, retired in phase 6 once `project.yml` built the moved
targets.

**Logic ports** (into `BetterRailKit`, tests ported with them; regression-prone logic only, no smoke or
formatting tests):

- Route search (day resolution, previous-evening trains, three days ahead), route-list organization, duration flags,
  `filterRouteData`.
- Ride progress, station delay, change stations / `replace-change-station`, arrival-alarm model.
- Fares and profiles, vouchers (Israel Rail OTP API, 5-minute cookie), recurring rides (day availability), device sync
  and identity, tip purchases, widget helpers, deep-link parsing.
- New: shared JSON fixtures in `apps/mobile/test/fixtures` that both the bun tests and swift-testing read, so the two
  implementations can't drift unnoticed. (Today the ride fixture is TypeScript, and Android's
  `DurationFlagsEquivalenceTest` compares against a reference algorithm.) Include a multi-leg ride and a cancelled or
  diverted train.

**Query layer:** a small `@Observable` query cache keyed like react-query (`["route-search", o, d, time]`). It covers
prefetch from the planner, stale-while-revalidate on route details, and refetch on foreground (`scenePhase`). Android's
`QueryClient.kt` is the model. In memory only, as in RN: nothing is cached on disk (open question 8).

## Phase 2: storage and legacy import

**Storage** (new data lives in the App Group container so extensions can read it):

| Data                                                                                                        | New home                                                                                                                                                                                                                                                                                                         |
| ----------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Favorites, recent searches, recurring rides, vouchers                                                       | versioned Codable files, written by the app only. No App Group copies in 3.0: the existing readers need only `defaultRoute` (the widget reads its configured intent, the watch its own favorites)                                                                                                                |
| Settings (theme, color scheme, filters, profile, alarm sound, display toggles, prompt counters, tip totals) | typed `@Observable SettingsStore` over App Group `UserDefaults`                                                                                                                                                                                                                                                  |
| Route plan (last origin/destination)                                                                        | `SettingsStore`, which also keeps writing `defaultRoute` for `StationIntent`                                                                                                                                                                                                                                     |
| Live ride (`ride.id`, `route`, `rideCount`, alarm stops)                                                    | Codable file in the App Group, next to `arrival-alarm.json`                                                                                                                                                                                                                                                      |
| Arrival alarm, Live Activity registrations, push-to-start token                                             | **unchanged**, already native (`arrival-alarm.json`, standard defaults)                                                                                                                                                                                                                                          |
| Device identity                                                                                             | **unchanged** Keychain item, read in place with expo-secure-store's lookup: service `app:no-auth`, then its authenticated and plain `app` variants; account `Data("device_identity")`; `AfterFirstUnlockThisDeviceOnly`. A locked read is not `errSecItemNotFound`: never create a new identity on a locked read |
| Language                                                                                                    | `AppleLanguages` in standard defaults (native per-app language). Import rule as in RN (`i18n.ts`, `_layout.tsx`): a language picked in iOS Settings (`AppleLanguages` differs from `syncedAppleLanguage`, both standard defaults) wins over `appLanguage` (AsyncStorage)                                         |
| Analytics identity                                                                                          | posthog-ios, seeded with `content.distinct_id` (fallback `content.anonymous_id`) and `opted_out` from `.posthog-rn.json`                                                                                                                                                                                         |

**Legacy import (`LegacyImport`)**, modeled on Android's `LegacyMigration`:

- **AsyncStorage reader.** Read `Library/Application Support/il.co.better-rail/RCTAsyncLocalStorage_V1/manifest.json`.
  A `null` value means the value is in a file named with the lowercase MD5 of the key: `root` is
  `63a9f0ea7bb98050796b649e85481845` and `.posthog-rn.json` is `41860ab2366cdf6149835585b400cc6d`. Every value is a JSON
  string, so `appLanguage` is `"he"` with the quotes. Fall back to the pre-v2 `Documents/R*AsyncLocalStorage*`
  folders. Read only; never move or delete.
- **Parser.** Repeat every `hydrate*` rule: `hideCollectorTrains` → `hideSlowTrains`, `profileCode` 1 → 0, clamp
  `trainSearchCount`, drop departed one-time rides. Theme ids other than the four public ones fall back to `default`
  (as on Android; RN still renders a stored hidden theme). Source keys: favorites are `root.favoriteRoutes.routes`
  (merge by route id); vouchers are `root.vouchers.vouchers` (merge by `confirmationCode`, keep the saved `phone`, keep
  each voucher until 24 hours after arrival, Israel time).
  Import `showHourIndex` and `useAlternateTimeFont`, which Android drops today; fix Android too. A store that is
  present but can't be parsed is _unreadable_, not empty.
- **Per-store ledger.** Stores: `routePlan`, `recentSearches`, `favorites`, `settings`, `ride`, `user`, `vouchers`,
  `recurringRides`, `appFlags` (`telemetry_disabled`, `appInstallDate`, `lastInAppReview`, `device_last_sync`,
  `posthog_user_properties[_sent]`, `seenLiveAnnouncement`), `language`, `posthog`.
  - A store is marked done only after its write succeeds.
  - Parse failures retry on later launches and are given up after 5. A protected-data (locked) read never counts as
    an attempt.
  - The import never overwrites data the user already changed natively.
- **Runs before first unlock.** The first launch of the new binary may be a background launch from a push or Live
  Activity before first unlock, when the AsyncStorage files are unreadable. Treat that as "retry", never "empty".
- **Gates on imported data.**
  - Device sync: both `PUT /device` and `DELETE /device` wait until `recurringRides` and the identity are resolved.
    RN deletes the device (and its identity) when the ride list is empty, so an unread list must never look empty.
  - Tips: import `recordedTipTransactionIds` and `totalTip` before handling any transaction; save a transaction's id and
    amount together before `finish()` (RN persists before finishing too).
  - Telemetry: no PostHog event, flag request or Sentry capture until the opt-out (`root.user.disableTelemetry`,
    `telemetry_disabled`) and the PostHog identity are read, so the first flag request uses the imported distinct id.
    Android keeps both SDKs off while they're unreadable.
  - Watch and quick actions: the first favorites publish waits until favorites are imported.
- **Ride continuity.**
  - Live Activity monitoring starts in the app delegate at launch, before any screen or the import, as the RN plugin
    does: a background start can deliver its update token before a screen exists.
  - A Live Activity running at upgrade time is adopted through `liveActivityRegistrations`. Accepted risk (2026-12-11):
    2.8.11 keeps that registry in memory only, so a ride started in 2.8.11 that is still running at the upgrade may
    not be adopted. No special handling.
  - An AlarmKit alarm survives the update (AlarmKit alarms belong to the bundle id). Merge the two alarm records by
    `rideId` / `alarmId`: system alarm ids and fire dates come from `arrival-alarm.json` (which also migrates the older
    App Group `arrivalAlarm` key); `leadMinutes`, the selected stops, stops that already rang and
    `pendingArrivalAlarmRemoval` come from `root.ride`.
- **Delete all data** also erases the RN files and cancels any pending import, so a delayed import or a rollback can't
  bring erased favorites, vouchers or the phone number back (Android does the same in `DataReset.kt`).
- **Cleanup.** Otherwise leave the RN files in place for at least two releases, so rolling back to an RN build (phased
  release paused) keeps the pre-upgrade data.

## Phase 3: app shell and design system

- **App structure.**
  - `@main App` with a `UIApplicationDelegateAdaptor` for APNs registration, quick actions and background pushes. The
    alarm `content-available` fallback replaces the JS `better-rail-arrival-alarm-notification` task.
  - One `NavigationStack(path:)` with a typed `Route` enum mirroring the expo-router tree.
  - Modals map to `.sheet` or `.fullScreenCover`, and RN form sheets map to `.sheet` + `.presentationDetents`, sized to
    their content.
- **Design system (`BetterRailUI`).**
  - Generated tokens, Heebo and theme fonts through `Font.custom` with `relativeTo:` so Dynamic Type keeps working.
  - Only the four public accent themes (default, Tel Aviv, Jerusalem, Haifa), as on Android. Hidden theme ids in
    stored settings fall back to default.
- **Liquid Glass mapping.**

  | RN                                                                 | SwiftUI                                                                                                                                                                                        |
  | ------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
  | `expo-glass-effect` `GlassView` buttons and chips                  | `.glassEffect(.regular.tint(…).interactive())`, `.buttonStyle(.glass / .glassProminent)`, grouped in `GlassEffectContainer`                                                                    |
  | Native header items (`unstable_headerRightItems`, `Stack.Toolbar`) | `.toolbar` with `ToolbarItem` / `ToolbarSpacer`, SF Symbols                                                                                                                                    |
  | Opaque themed headers (`enableLegacyHeaderAppearance`)             | `.toolbarBackground(.visible)` in the theme color, matching RN today (see open questions)                                                                                                      |
  | Bottom sheet over route details                                    | `safeAreaBar` / `.safeAreaInset(edge: .bottom)` glass panel                                                                                                                                    |
  | Form sheets with transparent glass background                      | default iOS 26 sheet material, `.presentationBackground` only where RN sets a color                                                                                                            |
  | `@expo/ui` ContextMenu / MenuView / Menu                           | `.contextMenu`, `Menu`                                                                                                                                                                         |
  | `@expo/ui` DatePicker, stepper, segmented control                  | `DatePicker`, `Stepper`, `Picker(.segmented)`                                                                                                                                                  |
  | Burnt toasts                                                       | small glass toast overlay                                                                                                                                                                      |
  | `react-native-haptic-feedback`                                     | `.sensoryFeedback`                                                                                                                                                                             |
  | Station morph (Reanimated shared transition)                       | standard `NavigationStack` push (decided 2026-12-12; RN `main` also slides, the morph never shipped) |
  | LegendList with `initialScrollIndex`                               | `ScrollView` + `LazyVStack` + `.scrollPosition(id:)` with an initial anchor (avoids the RN blank-gap problem)                                                                                  |
  | Hour index scrubber + bubble                                       | custom `DragGesture` strip, `.contentTransition(.numericText())`                                                                                                                               |
  | `react-native-video` onboarding clips                              | `VideoPlayer` / `AVPlayerLayer`                                                                                                                                                                |
  | `@ttsalpha/qrcode`                                                 | CoreImage `CIQRCodeGenerator`                                                                                                                                                                  |
  | In-app browser, calendar, share, review                            | `SFSafariViewController`, `EKEventEditViewController`, `ShareLink`, `requestReview`                                                                                                            |

- **RTL and language.** Layout direction comes from the app language, not the system. Changing the language writes
  `AppleLanguages` and rebuilds the root scene, with `.environment(\.locale)` and `\.layoutDirection`. That replaces
  `react-native-restart` and `setLayoutDirection`. A language picked in iOS Settings wins at launch (see the import
  rule). Spike this early: String Catalog lookups must follow the switch without a process restart; check the first
  RTL frame, localized station names and the English-only 12-hour clock.
- **Glass rule** (`glass-under-faded-ancestor`): never animate the opacity of a container that holds glass. Fade an
  opaque cover instead.

## Phase 4: screens, in dependency order

1. **Planner.** Swap spring and fling gesture, date picker, header chips (live ride, upcoming voucher), Handoff, Siri
   `RouteIntent` donation, route-list prefetch.
2. **Select station.** Search with Hebrew-keyboard mapping (port `packages/stations/src/search.ts`; Fuse.js is replaced
   by the same scoring rules), recents, favorites reorder (`.onMove` / drag), rename, context menu.
3. **Route list.** Date headers, offline state (`NWPathMonitor`), warning banner, hour index, card context menu
   (calendar, share), filter / fares / train-info-prompt sheets.
4. **Route details and active ride.** Timeline, delay badges, per-station forecasts, change-station swap, Start Ride
   (Live Activity through the kit), live sheet, arrival alarm `Menu`, train info sheet.
5. **Settings.** Language, UI settings (theme picker), live (recurring rides list), alarm sound previews, privacy
   (telemetry opt-out, delete all data: server `DELETE /device`, widget routes, quick actions), about, tip jar
   (StoreKit 2: `Product.products`, `Transaction.updates`, dedupe through `recordedTipTransactionIds`).
6. **Recurring ride, vouchers** (phone → code → passengers → QR; no swipe-back on the ticket), widget onboarding
   (iOS only). Decided 2026-12-12: the widget guide is Shabbat Times' drawn step-by-step guide adapted to Better Rail,
   not RN's screenshots; its strings live in the native-only `App/Resources/Native.xcstrings`.
7. **Platform glue.**
   - Quick actions (top 4 favorites) and WatchConnectivity sync (`WCSession` adapters in the app and watch targets).
   - `reloadAllTimelines` on route and favorite changes, and installed-widget analytics.
   - PostHog flags with RN's semantics: "not loaded yet" is not `false`. Jerusalem vouchers are on unless the flag is
     `false`; `force-app-update` compares its version-string payload to the app version; `show-train-info-prompt`.
     Opted-out riders still load flags (decided 2026-12-12), as posthog-react-native's `optOut()` only drops captures:
     posthog-ios starts opted out, so it requests remote config and `/flags` with the rider's distinct id but sends no
     events, person properties or lifecycle events, and Sentry stays closed (`TelemetryMode`).
     Target a `force-app-update` minimum of 3.0.0 only at iOS 26+, or riders kept on the RN build are sent to an update
     they can't install.
   - Sentry (`sentry-cocoa`, new project `ios`, disabled by telemetry opt-out).
   - Recurring-ride reminder notification tap → route list. Foreground presentation only for recurring reminders.
   - Handoff publishing as in RN: the planner (home), the route list (selected day) and route details (train numbers,
     `viaStationId`). Incoming Handoff uses `webpageURL`, falling back to `userInfo.href`.
   - Cold launch: URLs, Handoff, quick actions and notification taps that arrive before the scene or the import is ready
     are queued and handled once (RN queues until hydration and clears handled reminder responses).

Not ported:

- Dead code: the paywall stub, `station-hours`, announcements (behind kill switches), `live-permissions` (Android only).
- Live announcement onboarding (decided 2026-12-11).

## Phase 5: move the targets into apps/ios

The targets move once, straight into the native project. No temporary RN wiring is needed, because the RN iOS build stops
shipping when the native app does.

1. Copy `apps/mobile/targets/*` to `apps/ios/Targets/`. Until the native app ships, `apps/mobile/targets` stays the
   shipping copy; any fix there is ported to `apps/ios/Targets` in the same PR (add this to `AGENTS.md`).
2. Replace each target's local models, `stationsData.json`, API calls and App Group string literals with
   `BetterRailKit`, and its `RouteIntent` / `INStation` copies with the one shared file. Station loading (`Bundle.main`,
   `fatalError` on failure today) and widget string lookups (default table) move to the package resource and the new
   catalogs in the same change. `LiveActivitiesController`, `TokenRegistry` and `ArrivalAlarmScheduler` live in
   the kit and run in the native app process, replacing `RNBetterRail`.
3. Keep the bundle ids, widget kind, `IntentConfiguration` with `RouteIntent`, families, deep links, WatchConnectivity
   formats, the watch's on-disk `favorites` (JSON `Data` of nested stations with only `id` and the current locale's
   name; route id `origin.id + destination.id`) and the notification service extension's alarm handling exactly as
   they are. Raise deployment targets to
   iOS 26 / watchOS 26.
4. `Preview/` (the moved apple-preview) builds every target against the kit; `shoot.sh` Live Activity screenshots and
   mock widget timelines match the RN build's.
5. `apps/mobile/targets`, `ios-native` and `withBetterRailIos` are deleted in the phase 7 cleanup, not at ship time: the
   RN plugin references the target files, and an RN hotfix must stay buildable until the native app is stable.

## Phase 6: parity and upgrade QA

- **Side-by-side screenshots.** RN and native, compared with argent `screenshot-diff`: every screen in Hebrew and
  English, light and dark, default theme; the theme picker screens and the widget across all four themes; spot checks in
  Arabic and Russian. Differences are fixed or signed off.
- **Upgrade matrix on a device**, installing over the RN build users have (tagged 2.8.11, or the last RN release
  before 3.0.0) and over the latest RN build (same team and bundle id, so the data container is kept; never uninstall
  first):
  - Favorites, recents, settings, language (Hebrew RTL), telemetry opt-out, tip history, vouchers and recurring rides
    all carry over.
  - `PUT /device` reuses the same `X-Device-Id` and bearer secret.
  - A Live Activity in progress keeps updating and can be ended from the app.
  - A scheduled arrival alarm still rings and still moves on a server alarm push through the notification service
    extension.
  - Placed widgets keep their configured routes. Watch favorites and reorder sync still work. Quick actions open the
    right route.
  - Push-to-start auto rides are adopted.
  - The PostHog person is unchanged.
  - First launch happens in the background before first unlock (push), then the import completes on a later launch.
- **Performance.** Cold launch, planner → route list, route list first paint, compared against the RN build with
  Instruments. Same method as the Android perf round.
- **Rollback rehearsal.** RN → native → RN → native, with an edit and a "delete all data" along the way. RN comes back
  with pre-upgrade data (the RN files are untouched unless erased). Document what it loses (anything changed natively in
  between), and that RN edits made during a rollback aren't re-imported once the native import ledger is complete.

## Phase 7: release, then retire RN iOS

- **Builds.** An EAS custom build (`apps/mobile/.eas/build/native-ios.yml`, like `native-android.yml`) runs the
  generator, `xcodebuild archive`, the signed IPA export and the artifact upload in `apps/ios`, with EAS's remote
  `buildNumber`. It gets its own trigger: `store-release.yml` runs on version tags, checks the tag against
  `app.config.ts` and builds both platforms with `--auto-submit`, and a `v3.0.0` tag from the RN app already exists
  (2026-11-05). Before rollout, check App Store Connect for an existing 3.0.0 version record and the current build
  number. Inspect the exported app's and extensions' Info.plists and privacy manifests.
- **Rollout.** TestFlight, then a 7-day phased release. Before it starts, pin a buildable RN revision and runtime
  version, so one more RN build (or EAS Update for iOS <26 users) can still be cut.
- **OTA.** The native app has no EAS Update. Fixes go through review. Plan expedited review for launch week.
- **Clean up after stable:**
  - Remove the iOS side of `apps/mobile`: `targets/`, `withBetterRailIos`, `ios-native`, and the iOS-only JS such as
    `ios-helpers`, `arrival-alarm-native`, and `*.ios.tsx`, keeping what web or Android still use.
  - Delete legacy RN files two releases later.

**Follow-ups after parity** (behavior changes, so not part of the rewrite):

- Migrate the widget to `AppIntentConfiguration` with `CustomIntentMigratedAppIntent` (`intentClassName = "RouteIntent"`,
  same parameter names), so placed widgets keep their routes. Then drop the `StationIntent` extension.
- App Shortcuts and Siri (`NextTrainIntent`, `StartRideIntent` as `LiveActivityIntent`, compiled into the app target
  only, per `app-intents-gotchas`).
- Control Center controls.
- `NavigationSplitView` for the iPhone Duo / wide windows if that work lands in RN first.

## Open questions

1. **Minimum iOS:** decided 2026-12-11, iOS 26. Users below 26 keep the last RN build (the App Store serves the last
   compatible version); JS fixes can still reach them through EAS Update on that build's runtime version.
2. **watchOS minimum:** decided 2026-12-11, watchOS 26 for the watch app and watch widget, matching iOS 26.
3. **Headers:** decided 2026-12-12: match RN per screen. Planner draws its own header, route list and route details keep a
   transparent bar over the station photo, stacks using the legacy appearance (settings and similar) keep opaque themed
   bars, form sheets keep RN's sheet background. Spike screenshots: `apps/ios/Spikes/screenshots/headers/`.
4. **Live announcement onboarding:** decided 2026-12-11, not ported (as on Android).
5. **Version number:** decided 2026-12-11, the first native release is 3.0.0 (the App Store has 2.8.11 live).
6. **Storage:** decided 2026-12-11, versioned Codable files behind a repository interface (screens see value types only), with sync-ready records (stable id, `updatedAt`, delete markers) for a future Cloudflare sync. SwiftData stays a later, local swap.
7. **In-app language change vs widgets and Siri:** decided 2026-12-12: keep RN behavior (the in-app language writes the per-app `AppleLanguages`, which the widget and Live Activity extension pick up when it next launches; Siri, permission prompts and the share sheet follow the system language; the watch follows its own). Native matches this as-is (verified 2026-12-12).
8. **Offline after a cold launch:** decided 2026-12-11, no disk cache in 3.0: results stay in memory only, as in RN
   (align with RN first; a disk cache is a possible later feature).
9. **Package split:** decided 2026-12-11, one local package with separate ActivityKit and AlarmKit targets (above), so
   the watch and extensions link only what they can use.

## Order of work and review

- Phase 1 runs first and touches nothing that ships; it can land on main in small PRs as the kit grows.
- Phases 2–5 run on a long-lived branch with one local checkpoint commit per milestone (as on Android).
- Phase 6 gates phase 7.
- Agent setup as on Android: Opus implements, Codex and Gemini review each milestone.
