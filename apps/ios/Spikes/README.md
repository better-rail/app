# Spikes: header styles and the in-app language switch

Two phase 3 spikes from `../MIGRATION_PLAN.md`: open question 3 (opaque themed headers vs iOS 26 glass bars) and
"RTL and language" (open question 7). A throwaway app, `il.co.better-rail.spikes`, on top of `BetterRailKit` and
`BetterRailUI`. Nothing here ships.

## Run

From `apps/ios`:

```sh
Spikes/generate.sh
scripts/slot.sh build -- xcodebuild -project Spikes/Spikes.xcodeproj -scheme Spikes \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath Spikes/.build/DerivedData ARCHS=arm64 build
```

Launch arguments pick what the app shows:

- Headers: `-spike headers -screen planner|routeList|routeDetails|settings|uiSettings|filter -headerStyle A|B
[-scrolled YES] [-scheme light|dark] [-theme telAviv] [-AppleLanguages "(he)"]`. `settings` and `uiSettings` open the
  settings sheet over the planner (which stays B), `filter` the filter form sheet over the route list.
- Language: `-spike language` (no `-AppleLanguages`: the argument domain would shadow the app's own write). Add
  `-AppleLocale en_US` for a 12-hour device clock.

`scripts/side-by-side.py` (Pillow) pairs `screenshots/headers/<screen>-A-<variant>.png` with its B shot into
`screenshots/headers/side-by-side/`. `scripts/contact-sheets.py` builds one sheet per screen family (A left, B right,
one row per variant, two variants per sheet) into `screenshots/headers/contact-sheets/`. Screenshots are gitignored.

## BR-Test caveats

BR-Test is an iPhone Duo (the only iOS 27.1 device). On its cover panel iOS 27.1 moves the status bar and every
navigation bar item into a vertical bar on the trailing edge, so no top bar exists. The root controller opts out with
`preferredVerticalBarBehavior = .disabled` (UIKit only; SwiftUI has no modifier, hence the UIKit lifecycle). Presented
controllers make their own choice, so the spike also replaces the getter on `UIViewController` and every subclass that
overrides it. That covers the settings page sheet but not the detent form sheet: there the strip still covers the
sheet's top trailing corner (in Hebrew, the "Filter" title). The cover panel's status cluster also takes the top
trailing corner, so trailing bar items sit left of it, and in RTL the back button sits mid-bar.

## Headers (A: opaque, B: glass)

- A is RN's `enableLegacyHeaderAppearance`: `.toolbarBackground(.visible)` in the navigation theme's `card` color (the
  theme background, or React Navigation's white / #121212 for the default theme), accent tint. Bar items still get
  iOS 26 glass capsules.
- B is the iOS 26 default. Over the route header photo the bar uses a dark toolbar scheme and a light status bar (as RN
  does today), and switches back once the list scrolls under it.
- The mock-ups let the route header photo scroll with the list; RN pins it, so in RN the bar never sits over the list.
  Planner, route list and route details have no title in RN, so none here either. Route details shows the train's
  earlier stops (RN's "show full route") so it has room to scroll.
- Settings (`app/settings/_layout.tsx`) is a page sheet with its own stack: title in the heading font, `xmark` close
  button, minimal back button. With a theme that owns its surfaces the A bar is the page color, so A and B only differ
  once content scrolls under the bar.
- RN's form sheets have no header (`headerShown: false`), so the filter sheet compares the sheet background instead:
  A paints it in the theme background (RN's pre-glass `contentStyle`), B keeps the iOS 26 sheet material.

## Language switch (verified 2026-12-11)

Writing `AppleLanguages` and rebuilding the root with `.environment(\.locale)`, `\.layoutDirection` and a new `.id`
works without a restart. The first frame after the switch is fully RTL (one-frame cut in the recording).

| Lookup                                                                      | Follows the switch |
| --------------------------------------------------------------------------- | ------------------ |
| `Localized.string` / `.plural` with the default `Bundle.module`             | no (until restart) |
| `Text(LocalizedStringKey, bundle:)`                                         | yes                |
| `String(localized:bundle:locale:)` (`locale` only formats)                  | no                 |
| `LocalizedStringResource` with `.locale` set                                | yes                |
| `Localized.string` / `.plural` with the language's `.lproj` bundle          | yes                |
| SwiftUI system labels (`EditButton`, `Button(role: .cancel)`, search field) | yes                |
| `Locale.current`, `Bundle.main.preferredLocalizations`                      | no (until restart) |
| `Locale.preferredLanguages`                                                 | yes, immediately   |

Not following the switch: UIKit alert button order (LTR), share sheet (English, LTR; after a restart only the
in-process actions turn Hebrew), accessibility labels of system controls, the location permission prompt (English even
after a restart: the system language, not the app's), the widget (English: its extension has its own defaults), the App
Shortcut title in Spotlight (system language), the home screen name. The App Intent's result dialog, built in the app
process, uses the app's launch language.
