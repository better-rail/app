# Side-by-side screenshot matrix (Phase 6, simulator)

2026-12-12, BR-iPhone-2 (iPhone 18 Pro, iOS 27.0), base `fb1646ac`. RN is the Debug dev client (`il.co.better-rail`, JS
from Metro, telemetry off: dev opt-out plus `telemetry_disabled` and `user.disableTelemetry` seeded before the first
launch). Native is the Release simulator build (`SENTRY_DSN= POSTHOG_API_KEY=`) installed over it, so it imported the RN
data. Its API went through `scripts/qa-api-guard.py`. The guard log shows only reads: timetable searches, fares and
fare profiles. The licensed Tel Aviv fonts were present and bundled into both builds.

Shots, side-by-side compares (RN left) and a pixel-mismatch list (`compare/mismatch.tsv`) are in
`apps/ios/.build/qa/screenshots/{rn,native,compare,widget}/`. The walk scripts are in `tools/` (`seq.sh` drives both
apps through the same `betterrail://` links and taps).

State: route 3700 Tel Aviv - Savidor Center → 680 Jerusalem - Yitzhak Navon, Sun 13 Dec 2026 08:00, details for the
09:50 train; change route 680 → 1840 Karmiel 07:56. 3700→680 is a favorite; recents are Karmiel, Navon and Savidor.
Default theme unless a row says otherwise, status bar 9:41. Appearance comes from `simctl ui appearance`. RN switched
language in its own settings; native was launched with `-AppleLanguages`. Every RN state was captured again in the same
session, so both apps show the same data. The Phase 4 references (`.build/screenshots/rn-reference/`) remain the
English-light baseline for the menus, date picker, hour scrubber and context menus that Phase 4 signed off.

## Fixes

| Fix                                                                                                                                                                                                                                                                                         | Files                                                                                                          |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| Opaque settings-style bars (settings, voucher) lacked UIKit's hairline shadow under the bar. It's drawn now. In dark mode it is barely visible, as in RN.                                                                                                                                   | `Shared/HeaderStyles.swift`                                                                                    |
| Switches took the screen's blue tint. RN's `Switch` keeps the system green.                                                                                                                                                                                                                 | `Settings/SettingsComponents.swift`, `RouteList/SheetSettingsGroup.swift`, `Settings/LiveSettingsScreen.swift` |
| The Start Ride title overflowed its button when it didn't fit (Russian "начать поездку"). It now wraps onto two lines as RN's does. A title only slightly too wide (Hebrew) still runs into the padding on one line.                                                                        | `RouteDetails/RideButtons.swift`                                                                               |
| `recurring-ride?departureAt=` read the value as a real instant, so off Israel time the sheet showed the wrong hour (09:00 for RN's 08:00 on a Budapest-zone device). It's an RN timestamp, as `AppScreen` documents and RN passes, so route details now writes one and the sheet reads one. | `RecurringRide/RecurringRideScreen.swift`, `RouteDetails/RouteDetailsScreen.swift`                             |

None of these change shared behavior: Android's recurring sheet takes a `LocalDateTime`, not a link parameter, and the
other three fixes are iOS rendering only.

## Matrix

Core screens: English (en) and Hebrew (he), each in light (L) and dark (D).

| Screen                         | en L  | en D       | he L       | he D       | Notes                                                                                                                                      |
| ------------------------------ | ----- | ---------- | ---------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Planner (stations, Now)        | match | match      | signed-off | signed-off | RN shows the "New" chip after a relaunch; not ported (live announcement onboarding, open question 4)                                       |
| Select station (recents, fav.) | match | match      | match      | match      | The recents order follows each app's own selections since the import                                                                       |
| Route list                     | match | match      | match      | match      |                                                                                                                                            |
| Route details, direct          | match | match      | match      | match      | Long station names break lines differently (SwiftUI line breaking, a known exception); the info glyph is an SF Symbol in place of RN's PNG |
| Route list, with changes       | match | match      | match      | match      |                                                                                                                                            |
| Route details, change          | match | match      | match      | match      |                                                                                                                                            |
| Filter sheet                   | match | match      | match      | match      | The screen behind differs: link navigation, not the sheet                                                                                  |
| Fares sheet                    | match | match      | match      | match      | Same                                                                                                                                       |
| Recurring ride sheet           | fixed | fixed      | fixed      | fixed      | Departure hour (above)                                                                                                                     |
| Settings                       | fixed | signed-off | fixed      | signed-off | Hairline fixed. RN's dev build adds a "Test arrival alarms" row (`__DEV__` only); Release RN doesn't show it                               |
| Settings › Appearance          | fixed | match      | fixed      | match      | Hairline. The preview card's times follow the clock                                                                                        |
| Settings › Language            | fixed | match      | fixed      | match      | Hairline                                                                                                                                   |
| Settings › Alarm sound         | fixed | match      | fixed      | match      | Hairline                                                                                                                                   |
| Settings › Better Rail Live    | fixed | match      | fixed      | match      | Hairline                                                                                                                                   |
| Settings › Privacy             | fixed | fixed      | fixed      | fixed      | Switch green; hairline                                                                                                                     |
| Settings › About               | fixed | match      | fixed      | match      | Hairline                                                                                                                                   |
| Settings › Tip jar             | fixed | match      | signed-off | signed-off | The Hebrew title breaks after "על" instead of "ידיכם," (SwiftUI line breaking)                                                             |

Themes (Appearance screen, English):

| Theme     | Light      | Dark       | Notes                                                                                                                   |
| --------- | ---------- | ---------- | ----------------------------------------------------------------------------------------------------------------------- |
| Default   | fixed      | match      | Hairline                                                                                                                |
| Tel Aviv  | signed-off | signed-off | Licensed Brutalist font in both. The preview card's caps labels sit ~5pt lower than RN's (font metrics); hairline fixed |
| Jerusalem | fixed      | match      | Hairline                                                                                                                |
| Haifa     | fixed      | match      | Hairline                                                                                                                |

Home-screen widget (small, Tel Aviv → Jerusalem, live trains): **match** in all 8 theme × appearance states. The RN
widget (placed while RN was installed) and the native extension (the same placed widget after the upgrade) render pixel
for pixel alike. Neither copy follows the accent theme, so the four themes give the same widget.

Spot checks (light; dark was captured as well):

| Screen        | Arabic     | Russian    | Notes                                                                                                                                                                                       |
| ------------- | ---------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Planner       | signed-off | signed-off | "New" chip (above). Russian: Heebo has no Cyrillic, so RN lays out the labels with the fallback font's shorter line height and the planner sits ~5pt tighter; SwiftUI keeps Heebo's metrics |
| Route list    | match      | match      |                                                                                                                                                                                             |
| Route details | match      | fixed      | Russian Start Ride wraps                                                                                                                                                                    |
| Settings      | fixed      | fixed      | Hairline; RN's dev-only row                                                                                                                                                                 |

Other:

| Item                      | Result     | Notes                                                                                                                                                                                                              |
| ------------------------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Voucher order (en L, D)   | signed-off | The flow needs a Jerusalem route and the `jerusalem-vouchers` flag, which the RN dev client can't load (PostHog off). A bare `betterrail://voucher` shows an empty modal in both; RN keeps its header              |
| Active ride, force update | signed-off | Need a started ride (a production write) or a PostHog flag in RN                                                                                                                                                   |
| Train info sheet          | not shot   | Not reached in this pass                                                                                                                                                                                           |
| Known exceptions          | —          | Widget onboarding, the date/time wheel, the top glass toast (being removed), the calendar editor, SwiftUI line breaking for long station names                                                                     |
| Deep-link stacks          | —          | Links open some screens as the stack's root (RN: no back button on Appearance; native: a close button) and leave different screens behind sheets. These come from link navigation and aren't visible in user flows |

**Counts:** 94 items: 55 match, 27 fixed, 12 signed off (active ride, force update and train info not counted).

## Placed widget recheck (native extension, after the in-place upgrade)

- **Live trains:** pass. The widget shows the next train (20:05 after Shabbat, platform 2, train 7715).
- **Editing stations:** pass. Edit Widget lists the StationIntent stations. Picking Tel Aviv - Savidor Center reloads it
  with 20:02, platform 4 (`widget/01-after-edit-savidor.png`).
- **Opening links:** pass. Tapping the widget opens that route list (Savidor → Navon from 20:02,
  `widget/02-…`). `widget://route?originId=4600&destinationId=680&family=small` opens HaShalom → Navon (`widget/03-…`).
- **Broken configuration:** not produced. iOS's station picker has no way to clear a parameter. A placed widget whose
  archived intent lost a station takes `WidgetRoute(configuration) == nil`, which goes to `unconfiguredEntry()` ("Edit
  the widget to choose your stations.") in both `getSnapshot` and `getTimeline`.

## TargetsCheck

Retired. `project.yml` now builds the moved targets with everything the host checked: embedding under
`PlugIns/` and `Watch/`, shipping ids, `CFBundleVersion` from `CURRENT_PROJECT_VERSION`, per-target device family,
the watch icon, privacy manifests and the compiled intent definition. The host's own spec no longer built. The folder
and its `.gitignore` lines are gone; `MIGRATION_PLAN.md` notes the retirement.
