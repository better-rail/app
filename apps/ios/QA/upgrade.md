# Upgrade matrix and rollback rehearsal (Phase 6, simulator)

2026-12-12, BR-iPhone (iPhone 18 Pro, iOS 27.0), base `7bab35da`. The RN side is the Debug dev client
(`il.co.better-rail`, 3.0.0 JS from Metro). The native side is the Release configuration built for the simulator
(`-configuration Release -destination 'generic/platform=iOS Simulator' ARCHS=arm64 SENTRY_DSN= POSTHOG_API_KEY=`; `-sdk
iphonesimulator` fails because it compiles the watch targets against iOS). Artifacts, screenshots and file snapshots:
`apps/ios/.build/qa/upgrade/`.

## Keeping production safe

The seeded recurring rides make native device sync want `PUT /device`. With no Keychain identity (RN creates one only on
its first sync, and the seeded app never synced), `DeviceAPI.syncDevice` calls `DeviceIdentityStore.identity()`, which
**creates a new identity and registers a new device**, exactly as RN's `getDeviceIdentity` would. The imported live ride
also ends with `DELETE /ride` because its Live Activity is gone (RN's `isRideActive` does the same). Both would have
reached production.

What I did:

- `AppEnvironment.live()` now reads an `APIBaseURL` standard default on simulator builds only
  (`#if targetEnvironment(simulator)`; device and App Store builds always use production).
- `scripts/qa-api-guard.py` serves that URL on `127.0.0.1:8788`. It forwards reads (GET and the POST timetable search) to
  production, answers every write with 503 without forwarding it, and answers `DELETE /device` with 404, so "Delete all
  data" forgets the identity as after a real delete. Every request is logged with its device id and a hash of the secret
  (`api-guard.jsonl`).
- The default has to go into the app container's plist: `simctl spawn … defaults write il.co.better-rail …` writes the
  simulator's global domain, which the sandboxed app never reads. Use
  `defaults write "<data container>/Library/Preferences/il.co.better-rail" APIBaseURL http://127.0.0.1:8788/api/v1`, and
  pass `-APIBaseURL …` on the first launch as well. I removed the default at the end.
- For the RN rollback launches, `recurringRides` and `ride.id`/`ride.route` were stripped from the RN `root` (after checking
  it was byte-identical to the pre-upgrade copy), and the simulator Keychain was reset (`simctl keychain reset`). Otherwise
  RN would have sent `PUT /device` with the native-created identity, or `DELETE /device` and `DELETE /ride`.

The guard log shows that nothing was written: 7 blocked `PUT /device`, 1 blocked `DELETE /ride`, 1 `DELETE /device` (404),
and only timetable searches forwarded. RN had telemetry off throughout (`user.disableTelemetry`, `telemetry_disabled`,
PostHog `opted_out`). The native build had no PostHog key and an empty Sentry DSN.

## Seeding

- Through the RN UI (`rn-seed/`): three favorites (`HaShalom → Hof HaKarmel` labelled "Work" and dragged to the top),
  recents, the Jerusalem theme, dark, show train info, background pattern, hour scrubber, hide slow trains, up to 1
  change, Hebrew, and telemetry already off. A small Better Rail widget placed and configured to Savidor → Hof HaKarmel
  (the RN extension, `il.co.better-rail.BetterRailWidget`, per `IconState.plist`).
- In the files, with RN terminated (`scripts/qa-seed-rn-storage.py`; before and after copies in `01-after-ui-seed/` and
  `02-pre-upgrade/`): two Jerusalem vouchers on Monday with phone `0501234567`, three recurring rides (weekly auto, a
  disabled notify ride with a via station and a skip date, and a one-time ride), tips (24.8, two transaction ids), alarm
  sound `road` (picking one in the UI plays a preview), and a live ride (id, route, `rideCount` 12). Train times are
  written in RN's wall-clock convention for the simulator's zone (Europe/Budapest, not Israel), which also exercises
  `fromLegacyMillis`.

## Upgrade matrix

Native Release installed over the RN app with `simctl install` (data container kept, App Group kept). Screenshots are in
`native/`, the stored values in `03-after-upgrade/`.

| Item                                   | Result               | Evidence                                                                                                                                                                                                       |
| -------------------------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Favorites: order and label             | Pass                 | `02-favorites-order-label-recents.png`, `favorites.json` (Work first, label kept)                                                                                                                              |
| Recents                                | Pass                 | `recent-searches.json` (4 entries, RN timestamps)                                                                                                                                                              |
| Settings                               | Pass                 | `03-appearance-settings.png`, `10-filters.png`, `09-route-list-train-info-hour-index.png`, group defaults (theme, dark, train info, pattern, hour index, hide slow trains, max 1 change, `trainSearchCount` 2) |
| Alarm sound                            | Pass                 | `05-alarm-sound-road.png`                                                                                                                                                                                      |
| Language and RTL                       | Pass                 | `01-planner-hebrew-rtl-jerusalem-dark.png`; `AppleLanguages` = he                                                                                                                                              |
| Telemetry opt-out                      | Pass                 | `07-telemetry-disabled.png`; `disableTelemetry` = 1, ledger `telemetryChoiceWritten`                                                                                                                           |
| Tip history                            | Pass                 | `06-tip-history.png` ("24.8 $"), `tips.json` legacy baseline with both ids                                                                                                                                     |
| Vouchers                               | Pass                 | `08-voucher.png` (Mon 08:05 → 08:38, train 117, 2 passengers), planner chip, `vouchers.json` with phone                                                                                                        |
| Recurring rides                        | Pass                 | `04-recurring-rides.png`; the blocked `PUT /device` body carries all three rides field for field                                                                                                               |
| Stored ride                            | Pass                 | Imported, then ended because no Live Activity exists (`DELETE /ride` blocked; RN does the same); `rideCount` 12 kept                                                                                           |
| Placed widget keeps its route          | Pass                 | `11-widget-keeps-route.png` (Savidor → Haifa, now drawn by the native extension); tapping it opens that route list (`14-…`)                                                                                    |
| Quick actions                          | Pass                 | `12-quick-actions.png` (Work, then the other two, in order); the second opens Savidor → Navon (`13-…`)                                                                                                         |
| PostHog identity                       | Pass (stored values) | `legacyPostHogDistinctId` = RN `anonymous_id` `01a267d7-…`, `legacyPostHogOptedOut` = 1, both `posthog_user_properties` maps imported. The SDK itself didn't start (no key)                                    |
| Import ledger                          | Pass                 | `legacy-import.json`: all 11 stores in `done`, no attempts or abandoned stores, the three telemetry sources recorded                                                                                           |
| Device identity across native launches | Pass                 | Every native `PUT /device` in one install used the same `X-Device-Id` and secret hash                                                                                                                          |
| Before first unlock                    | Needs device         | The simulator has no data protection (`isProtectedDataAvailable` is always true). Covered by `aLockedReadRetriesWithoutCountingAnAttempt` and `aNativeRideAddedWhileRNStorageWasLockedKeepsTheRNRides`         |
| `PUT /device` reuses RN's identity     | Needs device/staging | The seeded RN app never synced, so there was no RN identity to reuse. Both apps use the same keychain group (`UE6BVYPPFX.group.il.co.better-rail`, checked in both binaries' entitlements)                     |
| Live Activity in progress              | Needs device         |                                                                                                                                                                                                                |
| AlarmKit alarm and its server push     | Needs device/staging | No sound on the simulator, and `simctl push` skips notification service extensions                                                                                                                             |
| Watch favorites and reorder            | Needs device         |                                                                                                                                                                                                                |
| Push-to-start auto rides adopted       | Needs device/staging |                                                                                                                                                                                                                |

## Rollback rehearsal

RN → native → RN → native → "Delete all data". Screenshots are in `rollback/`.

| Step                                          | Result      | Notes                                                                                                                                                                                                                 |
| --------------------------------------------- | ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Native leaves the RN files untouched          | Pass        | `diff -r` against `02-pre-upgrade/` was empty after the native session                                                                                                                                                |
| RN launches after reinstalling over native    | **Fail**    | Black screen on every launch, even after rebooting the simulator, and a crash when it goes to the background. Fixed only by swiping the app away in the app switcher. See B1                                          |
| RN comes back with its pre-upgrade data       | Pass        | After the swipe: Hebrew, Jerusalem dark, route plan, voucher chip, and the three pre-upgrade favorites (`02-…`, `03-…`)                                                                                               |
| RN loses what changed natively                | As designed | The favorite added natively (Savidor → Haifa) is missing in RN. Anything changed natively after the import is lost on rollback: favorites, settings, rides, vouchers, the route plan                                  |
| RN edit during the rollback isn't re-imported | Pass        | RN removed HaShalom → Navon. Back on native, it is still there (4 favorites), the route plan is native's, and `legacy-import.json` is unchanged (`05-…`)                                                              |
| Native over an RN-created scene session       | Pass        | Native launched normally                                                                                                                                                                                              |
| "Delete all data" in native                   | Pass        | `DELETE /device` sent once (guard answered 404) and the Keychain identity was removed. `RCTAsyncLocalStorage_V1` deleted, native stores emptied, the ledger `cancelled` + `resetFinished`, the telemetry opt-out kept |
| RN after native "Delete all data"             | Pass        | RN starts empty (`07-…`); the erased data doesn't come back                                                                                                                                                           |

### B1: RN shows a black screen after a rollback from native (open, Phase 7 blocker for rollback)

The native app's first launch creates its scene session with SwiftUI's own delegate. UIKit saves that configuration in the
data container (`Library/Saved Application State/il.co.better-rail.savedState/KnownSceneSessions`: delegate class
`SwiftUI.AppSceneDelegate`, not from the plist). An RN build installed over it restores that session, and the dev client
links SwiftUI, so the class resolves. The RN app then has a SwiftUI scene delegate with no SwiftUI `App`: the window stays
black, and `AppSceneDelegate.stateRestorationActivity(for:)` traps with "Missing AppGraph" when the scene deactivates
(`rollback/*.ips`). Relaunching or rebooting doesn't help; swiping the app away in the app switcher destroys the session,
and the next launch works. Native launched over RN's session works, so only native → RN is affected.

An App Store rollback (an RN build with a higher version) is an update, which keeps the data container and the session.
So every user who opened 3.0.0 would very likely get a black RN app until they force-quit it. This still needs
confirming on a device.

Fix options, none tried here:

- In the RN rollback build (`withBetterRailIos` AppDelegate): in `didFinishLaunching`, before scenes connect, call
  `requestSceneSessionDestruction` on every open session whose `configuration.delegateClass` isn't RN's `SceneDelegate`.
- In native, before 3.0.0 ships: return a plist-backed configuration (`UISceneConfiguration(name: "Default Configuration")`
  plus a matching `UIApplicationSceneManifest` entry). A restored session would then be looked up by name in whichever
  Info.plist is installed. SwiftUI's lifecycle has to keep working with that, so it needs a spike.

## Other observations (not bugs in the import)

- The widget renders in Hebrew after the upgrade, while the RN extension drew it in English after the language change.
  Both extensions follow `Bundle.main.preferredLocalizations`, so this is likely when each extension process last
  started. It belongs to the widget parity check (open question 7).
- On foreground, native sometimes sends two `PUT /device` within the same second (the foreground sync plus a queued
  retry). Unchanged state makes the second one a no-op on the server. Harmless, but worth a look in device sync.

## Bugs fixed

None in the import or upgrade path. Every store carried over as specified. B1 is open.

## Manual steps for Guy (phone, production or staging)

1. **Identity reuse.** On a phone with App Store 2.8.11 (or the last RN build), save a recurring ride so RN syncs (this
   creates the identity). Record `X-Device-Id` from Proxyman (SSL proxying for `api.better-rail.co.il`) or the API logs.
   Install 3.0.0 from TestFlight over it and open it. The first `PUT /device` must carry the same `X-Device-Id`, get 2xx
   (not 401/409), and no new device row may appear.
2. **Before first unlock.** Before upgrading, add a one-time auto ride in RN about 20 minutes ahead. Install 3.0.0, reboot
   the phone and don't unlock it until after the ride's push time. Then unlock and open the app. Everything above must be
   there, and the ledger (Xcode → Devices → Download Container → `AppGroup/.../legacy-import.json`) must show every store
   in `done` and no `attempts`.
3. **Live Activity in progress.** Start a ride in RN and keep the Live Activity on the Lock Screen. Update to 3.0.0 from
   TestFlight. The activity must keep updating on the next server push, and opening 3.0.0 must show the ride and end it
   with Stop. (Accepted risk: a 2.8.11 ride may not be adopted.)
4. **AlarmKit.** In RN, set an arrival alarm on a live ride, then update. The alarm must still be scheduled, must move
   when a delay push arrives (notification service extension), and must ring at the new time.
5. **Watch.** With the watch app showing favorites, update the phone. The watch must still list them; reorder on the
   watch and check the phone order; add a favorite on the phone and check the watch.
6. **Push-to-start.** With a weekly auto ride due, let the server start it after the upgrade. The activity must start,
   and the app must show the ride on open.
7. **B1 on hardware.** After 3.0.0 has been opened, install the previous RN TestFlight build. Check for the black screen,
   and that swiping the app away fixes it.

## Reproduce

```sh
python3 -I apps/ios/scripts/qa-api-guard.py --port 8788 --log apps/ios/.build/qa/upgrade/api-guard.jsonl
python3 -I apps/ios/scripts/qa-seed-rn-storage.py "<RN data container>/Library/Application Support/il.co.better-rail/RCTAsyncLocalStorage_V1"
```
