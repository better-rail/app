# Station Notifications Redesign

## What a rider actually needs

A rider following stations in Better Rail wants timely warnings before heading out—delays, cancellations, suspensions, and planned works—without noise from lines they don't take (e.g., 8 lines at Tel Aviv HaShalom) or days they don't ride (weekends vs. Sun–Thu).

Everything in the flow should optimize for four jobs:
1. **Find it where you expect it** (both Service Status and Settings, plus right on any Station Card).
2. **Start in one tap** using the stations already in your planned route and favorite routes—or fast search across all stations.
3. **See and adjust filters at a glance** (which lines, which days) without navigating a deep screen stack.
4. **Silence one station or everything cleanly** without stranded off-states or hunting through row menus.

---

## Problems with the current flow

1. **Missing from Settings:** Station Notifications can only be reached from a bare bell icon on Service Status (or scrolled to halfway down a Station Card). A rider going to Settings to manage or disable notifications finds nothing.
2. **Three pushed screens for a lightweight task:** Hub (`NotificationsSetupScreen` / `NotificationsScreen`) → pushed full-screen station picker (`NotificationsSelectStationsScreen` / `NotificationsStationsScreen`) + pushed station edit screen (`StationAlertEditScreen` / `NotificationsStationScreen`) → Station Card. Too much hierarchy for toggling stations and picking 2 filters.
3. **Bloated inline Station Card section:** On `StationScreen`, turning alerts on expands a full checklist of every line calling at that station (8+ rows at hub stations) plus a schedule picker inline between Notices and Entrances. Meanwhile, tapping the bell button in the station header just scrolls down to that card instead of acting immediately.
4. **Redundant & confusing row controls on the Hub:**
   - Followed rows show a pencil icon opening a 2-item dropdown ("Choose lines", "Remove"), even though tapping the row also opens the edit screen—and for 1-line stations, "Choose lines" leads to a screen with no lines to choose.
   - Suggested rows from favorites look almost identical to followed rows, with no `+` affordance to show they are quick-add suggestions, and ignore the rider's currently planned route.
   - An extra explanatory sentence ("Tap a station to choose which of its lines…") is needed only because rows don't clearly communicate their state and tappability.
5. **Awkward turn-off & edit lifecycle:**
   - Turning off a station inside `StationAlertEditScreen` collapses the card in place and leaves the rider stranded on a dedicated edit page for an unfollowed station.
   - There is no way to turn off all station alerts at once.
6. **Weak permission, sync, and empty states:**
   - When notifications are off, the Hub shows an enable button at the top while still letting taps trigger redundant denied-permission alerts.
   - Sync failures show passive text with no retry button.
   - The empty state is plain grey text above a `+ Choose Stations` row.
   - On Android, `NotificationsScreen` uses `SettingsScaffold` (with `ThemeBackground`) while `NotificationsStationsScreen` uses `StatusScaffold`, breaking visual continuity with Service Status.

---

## The new flow

The backend contract (`PUT`/`DELETE /station-alerts`, `StationAlert(stationId, lineIds, dayTypes)`, max 30 stations, and the debounced syncers) stays unchanged.

### Entry points

1. **Service Status top bar (bell icon):**
   - **0 stations:** outlined bell.
   - **≥1 stations, permission granted:** filled accent-tinted bell.
   - **≥1 stations, permission off or Android channel muted:** slashed bell in the error/warning color so paused alerts are immediately visible.
2. **Settings screen (features group):**
   - New `🔔 Station Notifications` row alongside Better Rail Live and Widget.
   - Trailing status detail shows the active count (e.g., `2 stations`), `Off` when empty, or `Paused` (in error color) when stations are followed while system notifications are disabled/muted.
3. **Station Card (`StationScreen`):**
   - **Header bell button:**
     - When **off**: 1 tap follows the station immediately (all lines, always; prompts for permission if needed), matching the compact map card.
     - When **on**: opens `StationAlertSheet` directly so the rider can adjust lines/days or turn alerts off without scrolling.
   - **Compact `StationAlertsCard` (replaces the inline expanding checklist):**
     - Single clean toggle row: bell badge + status title ("Notify me" / "Alerts on") + description or active filter summary (colored line dots + line name/count + schedule) + Switch.
     - When on and permission is denied/muted: compact tappable warning strip opening system settings.
     - When on: one compact footer action row ("Customize lines & days" — or "Change schedule" for 1-line stations) that opens `StationAlertSheet`.

### Screen 1 (Hub): Station Alerts (`NotificationsSetupScreen` / `NotificationsScreen`)

One cohesive screen using the Service Status visual language on both platforms (grouped inset cards on iOS; M3 Expressive `StatusScaffold` + segmented rows on Android).

- **Top bar:** Title ("Station Notifications") + trailing `+` button once at least one station is followed.
- **Status banners (shown only when relevant):**
  - **Permission off / denied (with ≥1 station):** Error-tinted card explaining alerts are paused, with a primary action button ("Enable Notifications" when requestable, "Open Settings" when denied).
  - **Android channel muted (app notifications on, `station_alerts` channel off, ≥1 station):** Error-tinted card with direct button to open the channel's OS settings.
  - **Sync offline:** Quiet offline notice explaining choices will sync automatically once connected.
  - **Sync failed:** Error-tinted notice with an explicit **Retry** button triggering an immediate sync.
- **Empty state (0 followed stations):**
  - **Onboarding hero card:** Bell emblem, short headline ("Stay ahead of delays"), concise description, and primary `"Choose Stations"` button opening `AddStationsSheet`. If notifications are already denied in OS settings, includes an inline `"Open Settings"` prompt.
  - **Quick add from your routes (when planned route or favorite routes have stations):** Grouped list of up to 4 stations (planned route first, then favorites, deduplicated) with an explicit trailing `+` pill button for 1-tap setup.
  - **Footer:** Brief data-source disclaimer.
- **Active state (≥1 followed stations):**
  - **Your stations:** Grouped list of followed stations. Each row displays:
    - Circular station photo.
    - Station name.
    - Scannable filter summary with colored line dots when narrowed: shows the **actual line name** when 1 line is selected (instead of generic "1 line"), line count for 2+, or "All lines", paired with schedule ("Always", "Sun–Thu", or "Fri–Sat"). Showing both dimensions makes filterability self-evident without helper text.
    - Trailing chevron (no pencil menu). Tapping opens `StationAlertSheet`.
    - On iOS, long-press context menu also offers Customize, Station details, and Turn off alerts.
  - **Add station row:** Clear `+ Add station` action below the list (disabled/replaced with a 30-station limit note when full).
  - **Quick add from your routes (when unfollowed stations exist and under limit):** Up to 5 suggested stations from planned route + favorites, clearly distinguished with trailing `+` buttons.
  - **Footer:** Subtle destructive **`Turn off all alerts`** button (opens a confirmation dialog before clearing all stations and unsubscribing from the server) + quiet data-source note.

### Sheet 1: Add Stations (`AddStationsSheet`)

Modal sheet (`.sheet` on iOS; `ModalBottomSheet` on Android) presented directly from the Hub screen.

- **Header:** Title ("Choose Stations") + selection count when >0 + `"Done"` button.
- **Search bar:** Instant search across Hebrew, English, Arabic, Russian, and station aliases (`StationSearch`), with a clean empty-search state when nothing matches.
- **Smart ordering (when search is empty):**
  1. **From your routes** (frozen snapshot of planned route + favorite stations when the sheet opens, so tapping checks a station in place without rows jumping away).
  2. **All stations** sorted alphabetically in the active language.
- **Rows:** Crisp circular station photo (never blurred under a checkmark), station name, and a clear trailing checkmark indicator + subtle accent highlight when selected. Tapping toggles immediately (requesting notification permission on the first station if undetermined, or showing the 30-station limit dialog when full).

### Sheet 2: Station Alert Settings (`StationAlertSheet`)

Reusable modal sheet opened from **both** Hub rows and the Station Card.

- **Header:** Station photo + station name + close button.
- **Permission warning:** If followed while system notifications/channel are off, shows a compact warning banner with `"Open Settings"`.
- **Unfollowed fallback** (e.g., legacy deep link to an unfollowed station): Offers a single `"Enable alerts"` CTA that turns alerts on and reveals the filters in place.
- **Lines section (hidden automatically for 1-line stations):**
  - `"All lines"` row + every line calling at the station on any timetable, each with its official color bar and checkmark. Tapping toggles via `StationAlert.toggle` / `toggleChoice`.
- **When section:**
  - 3-way segmented control: **Always** | **Sun–Thu** | **Fri–Sat**.
  - When **Sun–Thu** is selected, shows a short caption noting night trains are included.
- **Actions footer:**
  - When opened from the Hub (not already on a Station Card): `"Station details"` link row that closes the sheet and opens the Station Card.
  - Destructive **`Turn off alerts`** button that unfollows the station and immediately dismisses the sheet.

---

## What was removed or merged

- **Removed pushed `NotificationsSelectStationsScreen` / `NotificationsStationsScreen`:** Replaced by `AddStationsSheet` presented modally over the Hub. Removed `NotificationsStationsKey` on Android; on iOS, legacy deep link `betterrail://settings/notifications-stations` opens the Hub with `AddStationsSheet` presented.
- **Removed pushed `StationAlertEditScreen` / `NotificationsStationScreen`:** Replaced by the reusable `StationAlertSheet`. Removed `NotificationsStationKey` on Android; on iOS, legacy deep link `betterrail://settings/notifications-station?stationId=X` opens the Hub with `StationAlertSheet` presented for that station.
- **Removed inline expanding line/day checklist from `StationAlertsCard`:** Replaced by a compact status/toggle card that launches `StationAlertSheet` when customizing.
- **Removed `StationListItem`'s pencil dropdown menu and `tapToChooseLines` hint text:** Replaced by clean disclosure rows with self-explanatory line/schedule summaries and direct sheet editing.
- **Merged planned route + favorite routes into one `suggestedAlertStations` helper** (shared and unit-tested on both platforms) instead of suggesting only favorites.
