# Phase 6: performance check (native vs RN)

Run on 2026-12-12 at base `7bab35da`. Raw data, videos, frame strips and the profile are in
`apps/ios/.build/qa/performance/` (gitignored). The scripts are in `apps/ios/scripts/perf/`.

## Result

The native app is as fast as the RN app or faster on all three metrics, and uses about half the memory.

| Metric | RN median / p90 | Native median / p90 |
|---|---|---|
| Cold launch → planner drawn | 2546 / 2742 ms | 2285 / 2358 ms |
| Planner → route list: navigation settled | 680 / 717 ms | 646 / 670 ms |
| Route list first paint: first rows on screen | 346 / 385 ms | 326 / 348 ms |
| Route list first paint: rows settled in place | 680 / 717 ms | 618 / 647 ms |
| Memory (phys. footprint) at the planner | 89 / 89 MB | 37 / 37 MB |
| Memory on the route list | 115 / 130 MB | 59 / 59 MB |

- **Runs:** 10 per app, in two alternating blocks of 5 (native, RN, native, RN), each block on a clean install. The
  host's 1-minute load average was 6.5–19.7 (median 9.8).
- **More native runs:** a further block of 5 native runs at load 10–23 agrees: launch 2473 ms, first rows 340 ms,
  navigation settled 667 ms, rows settled 623 ms (medians).
- **Native's first paint wasn't right, though.** It was quick but showed the wrong frames (see below). The fix makes
  the frames right and costs about 80–100 ms on the tap ("Fix: before/after").
- **These numbers are from the base commit,** when the list still opened with the zoom transition. `ebb2bdd1` has
  since switched it to the standard push; the before/after below is measured on that.

## Method

- **Builds.** Both apps are Release simulator builds with bundle id `il.co.better-rail` (arm64), measured one at a time.
  - RN is `apps/mobile` at the base commit with the JS bundle embedded and no Metro (`APP_VARIANT=production`,
    `EXPO_NO_DOTENV=1`, no PostHog key).
  - For the measurement build only (not committed), RN's `Sentry.init` had no DSN and no replay integration, and
    expo-observe dispatch was off. With `enabled: false` alone, sentry-cocoa still started and ran session-replay
    captures on the main thread during launch.
  - Native was built with `SENTRY_DSN=` and no PostHog key, so neither app sends telemetry and neither runs Sentry.
  - At the time of this comparison, both production apps buffered Sentry replay for errors (`onErrorSampleRate` 1).
- **Device.** BR-iPhone (iPhone 18 Pro simulator, iOS 27.0), English, light mode, TZ Asia/Jerusalem.
- **Route.** 3700 → 680, departing tomorrow 08:00, set in the planner's date picker every run.
- **One run** (`measure.py`):
  1. Terminate the app and cold launch it with `simctl launch`, recording the launch.
  2. Read the footprint at the planner.
  3. Set the date and wait 4 s for the planner's prefetch. Both apps prefetch the list's search, so the list draws from
     the cache and network time is out of the measurement.
  4. Record the tap on Find Routes and read the footprint on the route list.
  - Each block starts with one warm-up run that isn't kept.
- **Timing comes from video.** The recordings come from `simctl io recordVideo`, which writes a frame per screen change
  with its capture time. `analyze.py` compares downscaled frames:
  - **Launch** runs from the first frame that leaves the home screen (the launch zoom starts) to the first frame after
    which the screen stays at the drawn planner.
  - **Tap** runs from the first frame that changes after the tap (the button's highlight) to:
    - the header band settling (the navigation finished, bar buttons included);
    - the list band settling (rows drawn in place);
    - the first frame whose list area is at least half as white as the final list (rows on screen, wherever they are).
  - "Settled" means staying within 3/255 of the final frame, just above h264 noise. So the last pixels of an easing
    animation don't count, in either app.
  - A run is checked against a screenshot taken as its recording stopped.
- **Memory** is `footprint` (physical footprint) of the app process.

## Limitations

- **Simulator only.** Times reflect the Mac, not phone hardware. Compare the two columns, not the absolute values.
- **The host was busy.** Another project's simulator and other agents' builds were running. Load swung from about 7 to
  over 500 during the session. The alternating blocks spread slow periods over both apps.
- **Cold launch here is "process not running, caches warm".** Neither app had been evicted from the file cache.
- **First rows uses whiteness, so it only works in light mode.**
- **Recorders.** argent's screen recorder (30 fps) lost real time under this load: it showed a planner seconds after
  screenshots did. The simctl recorder was used instead.
- **The transitions differed in the baseline.** At the base commit native used the zoom transition and RN slides. The
  navigation-settled numbers include each app's own animation.

## Profile: native tap → route list (Time Profiler, before the fix)

- **Main thread.** From the tap to the settled list it used about 420 ms of CPU, spread over about 900 ms of wall time
  on the loaded host.
  - Most of it is SwiftUI building new view types the first time. The runtime's protocol-conformance lookups
    (`swift_conformsToProtocolMaybeInstantiateSuperclasses`) are the top symbol: 15% on the main thread, more on
    AttributeGraph's background layout queue.
  - The app's own code is small:
    - `RouteIntentDonation.donate`: about 8 ms;
    - the `RouteListScreen` and `RouteListResults` bodies;
    - each row's `RouteSharing.shareText` (the context menu's ShareLink is built eagerly);
    - `Localized.bundle(for:)`, which looked up the `.lproj` path for every string.
- **The video showed a first-paint defect RN doesn't have** (`frames/native-before-tap.png`):
  1. The zoom opened on a spinner although the planner had prefetched the search. `RouteListModel` only gets the
     cached data after an actor hop, so the first frames had none.
  2. The rows then appeared scrolled to the day's first train (00:02) and jumped to 08:05. The list's initial scroll
     position is computed when it first gets data, which was a frame after the list appeared.
  - RN (`frames/rn-tap.png`) and Android (`RouteListViewModel`'s `peekSearch` first frame) draw the cached rows at the
    right position from the first frame.

## Fix: the route list opens on the prefetched rows

- **The route list opens on the prefetched rows.**
  - `PlannerScreen`'s prefetch keeps its latest result in `PlannerState.prefetchedSearch`, which isn't observed.
  - `RouteListModel` is seeded with it when the key (stations and time) matches. Its observation then refetches and
    updates as before. "Delete all data" clears it.
  - The first frame now has the rows at 08:05, with no spinner and no jump.
  - The screens look the same once settled.
- **`Localized.bundle(for:)` also caches the language's bundle**, so the path is looked up once per language.

### Before/after

Measured at `47c3461e`, which uses the standard push transition. "Before" is the same build with
`RouteListScreen` passing `cached: nil` (the seed off); "after" is the commit as is. Release simulator builds, 10 runs
each in alternating blocks of 5. Each block waited for a load average under 30 (block loads 29.6, 5.3, 28.0, 2.7; runs
1.7–26.5).

| Metric | Before median / p90 | After median / p90 |
|---|---|---|
| Cold launch → planner drawn | 2050 / 2150 ms | 1909 / 2043 ms |
| Tap → first route rows on screen | 268 / 293 ms | 346 / 360 ms |
| Tap → navigation and rows settled | 580 / 590 ms | 678 / 697 ms |
| Memory at the planner / route list | 37 / 58 MB | 37 / 56 MB |

**The fix doesn't speed anything up; it trades about 80–100 ms for correct frames.**

- **Before** (`frames/head-before-tap.png`): the push starts sooner, about 210 ms after the tap. It slides in a spinner,
  then rows at 00:02, then they jump to 08:05, all during the slide.
- **After** (`frames/head-after-tap.png`): the push starts about 270 ms after the tap, because the rows are built before
  the first frame. The list slides in with the 08:05 rows and nothing changes after that.
- **Compared with RN:** "after" settles in about the time RN did in the baseline (680 / 717 ms). RN also builds its rows
  before its push.
- **The launch difference is host load, not the fix.** Launch code is the same in both builds, and the after blocks ran
  at lower load. So if anything, the tap cost is understated.

The seed is in the tree because RN and Android both draw the right rows from the first frame. Taking it out (pass
`cached: nil`) gets back the 80–100 ms along with the spinner and the jump.

The first after block (`summary-after-discarded.md`) is void. It ran at load 120–550 and overlapped another agent's use
of the simulator.

## Reproduce

```sh
# inside one `scripts/slot.sh sim -- …` job (uses its $SIM_UDID); app paths are Release simulator builds
scripts/perf/compare.sh <out> 2 5 native=<native.app> rn=<rn.app>   # MAX_LOAD (default 30) gates each block
PYTHONPATH=scripts/perf python3 scripts/perf/summarize.py <out>   # --reanalyze re-times the saved videos
```
