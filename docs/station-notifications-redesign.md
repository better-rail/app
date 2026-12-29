# Station Notifications Redesign

## Design principles

A rider following stations wants disruption alerts without noise from irrelevant lines or days, in a calm, native interface with minimal text:

1. **Continuous single-screen structure (0 ↔ 1 ↔ N):** No separate onboarding hero screen that swaps out when the first station is added. The Hub keeps the same layout, top bar, and `Your stations` section at all counts—at 0 stations it simply holds the `Add station` row, and adding a station smoothly inserts a row directly above it.
2. **Labels over sentences:** Cut hero paragraphs, sheet subtitles, explanatory hints, disclaimers, and confirmation dialogs. Every element is a concise label or direct action; no instruction appears twice.
3. **Native swipe-to-remove + Undo:** Removing a station uses platform-native swipe (`SwipeToDismissBox` on Android, `.swipeActions` / `.onDelete` + `EditButton` on iOS) plus a clear `Remove` action inside the station's sheet. Removal takes effect immediately with an **Undo** action (M3 `Snackbar` on Android, bottom Undo bar on iOS) that restores the exact `StationAlert` (preserving lines, days, and list position) rather than gating behind a confirmation dialog.
4. **Native platform primitives:**
   - **Android (Material 3):** `Scaffold` + collapsing `LargeTopAppBar`, `LazyColumn` with `animateItem()`, `SwipeToDismissBox`, `ListItem`, `HorizontalDivider`, `ModalBottomSheet`, `FilterChip`, `Checkbox`, `SingleChoiceSegmentedButtonRow`, `Switch`, `Snackbar`.
   - **iOS (SwiftUI):** `List(.insetGrouped)`, `Section`, `.swipeActions`, `.onDelete`, `EditButton`, `Form`, `Picker(.segmented)`, `Toggle`, `.searchable`, `.sheet` with detents.
5. **Leading line-color indicators instead of station photos:** At 40dp list scale, circular station photos are visually noisy concrete/sky thumbnails that don't help distinguish stations. Replacing photos with standard native list rows—using leading official line-color bars for the lines each station alerts on—makes the list calmer and faster to scan.

---

## Entry points

1. **Service Status top bar:** Bell icon reflects live state (outlined when empty, filled accent-tinted when active, error-tinted slashed bell when paused/muted).
2. **Settings:** `🔔 Station Notifications` row in the features group with concise trailing status (`Off`, `<N> stations`, or error-tinted `Paused`).
3. **Station Card:**
   - **Header bell:** 1-tap follow when off; opens `StationAlertSheet` directly when on.
   - **Compact `StationAlertsCard`:** Single native list/toggle row (no inline expanding checklist). When off: `Notify me` + Switch. When on: `Alerts on` + active summary (`All lines`, `<Line>`, or `2 lines`, plus `· Sun–Thu` / `· Fri–Sat` when limited) + Switch; tapping the row opens `StationAlertSheet` (and a compact settings banner appears if permission is off).

---

## Screen & sheet flow

The backend contract (`PUT`/`DELETE /station-alerts`, `StationAlert(stationId, lineIds, dayTypes)`, max 30 stations, and debounced syncers) is unchanged.

### Hub (`NotificationsScreen` / `NotificationsSetupScreen`)

- **Top bar:** Title (`Station Notifications`) + persistent `+` button (and iOS `Edit` button when ≥1 station).
- **Compact status banner (only when relevant):** 1-line tonal row with a direct action (`Notifications off` → `Settings`/`Enable`, `Alerts muted` → `Settings`, `Not synced` → `Try Again`, `Offline`).
- **Section 1 — `Your stations`:**
  - Followed stations as native list rows: leading line-color bars (every calling line when watching all lines), station name, `<lines>` supporting text (`All lines`, `<Line>`, `2 lines`), plus `· <schedule>` only when limited, trailing chevron. Swipe to remove with Undo; tap to open `StationAlertSheet`.
  - Persistent `+ Add station` row at the end of the section (hidden when at the 30-station limit, replaced by the limit label).
- **Section 2 — `From your routes` (when unfollowed stations exist from planned route or favorites):**
  - Standard native list rows with station name, the lines adding it would follow as supporting text, and trailing `+` icon button for 1-tap add.

### Which lines a station starts with

People care about their lines, not about stations. However a station is followed (a suggestion, the picker, the card's bell or switch), it starts with only the lines that run between it and the other end of the rider's routes: the favorites and the route in the planner. With a change on the way, those are the lines of the leg from that station (`UserLines.alertLineIds` on iOS, `suggestedAlertLineIds` on Android). A station on none of the rider's routes starts with all its lines. The rider can change them in `StationAlertSheet`; stations followed already are left as they are.

### `AddStationsSheet` (Modal sheet)

- Search field (`StationSearch` across Hebrew, English, Arabic, Russian, and aliases) + `Done` action.
- When search is empty: compact `From your routes` `FilterChip`s (Android) / quick-pick section (iOS) frozen on open so items don't jump when tapped, followed by alphabetical `All stations` with native checkboxes/checkmarks.
- Empty search shows `No matching stations`.

### `StationAlertSheet` (Reusable modal sheet)

- Opened from Hub rows or from the Station Card.
- **Header:** Station name (no subtitle or photo).
- **Permission warning (if followed while off/muted):** Compact 1-line banner with `Open Settings`.
- **Lines (hidden for 1-line stations):** `All lines` + each calling line with its color bar and native checkbox/checkmark.
- **Your travel days:** 3-way segmented control (`Every day` | `Sun–Thu` | `Fri–Sat`). The days are the ones the rider travels on, so they choose which disruptions count, not when a notification may arrive: planned works are told of the evening before (20:30–22:30), by the day of the works (`apps/api/src/station-alerts/upcoming.ts`).
- **Actions:** `Station details` row (when opened from Hub) and destructive `Remove` button (unfollows, dismisses immediately, and triggers Undo on the Hub).

---

## What the alerts say

An alert has to be something to act on (`apps/api/src/station-alerts/derive.ts`):

- **A train** cancelled or 15 minutes late, by its time and destination: `The 16:48 to Herzliya is cancelled`. Once per train, again only if it gets much later, is cancelled too, or runs after all. No all-clear follows, and nothing is said of a late train that is all but here.
- **Several trains** badly late at once (3 or more): `Severe delays – trains are running up to 25 minutes late`.
- **A closed stretch** or planned works: `No service between Herzliya and Tel Aviv - Savidor Center`.
- **Good service has resumed** follows only a closed stretch or severe delays, and only once no train at the station is late or cancelled.

---

## What was removed or merged

- Removed the separate pushed `NotificationsSelectStationsScreen` / `NotificationsStationsScreen` and `StationAlertEditScreen` / `NotificationsStationScreen` (replaced by modal `AddStationsSheet` and `StationAlertSheet`; legacy iOS deep links open the Hub with the corresponding sheet).
- Removed the empty-state onboarding hero card, disclaimer footer, sheet subtitle, night-train helper sentence, `Remove all`, and pencil dropdown menus.
- Removed circular station photos from all notification list rows and sheets.
- Removed the inline expanding line/day checklist from `StationAlertsCard`.
