# Screens

Each feature's screens go in `App/Screens/<Feature>/` (`Planner/`, `SelectStation/`, `RouteList/`, `RouteDetails/`,
`Settings/`, …), mirroring the RN screen they replace, which the file's doc comment names. Pieces used by more than one
feature live in `Shared/` (route card, station header, header styles, environment values), or in `BetterRailUI` when an
extension needs them too (station photos, glyphs, theme, glass styles). A screen reads `AppEnvironment` and `Router` with
`@Environment(AppEnvironment.self)` / `@Environment(Router.self)`, the theme with `@Environment(\.appTheme)`, and the
language with `@Environment(\.appLanguage)` and `\.uses12HourClock` (set by `AppRoot`; use `Localized.string` for text).
Keep the screen a thin container that reads those and passes values and closures to a pure content view, which gets the
`#Preview` (with `RouteFixtures` and `.appLanguage(_:)`), since previews have no `AppEnvironment`. Pick the screen's
header from `Shared/HeaderStyles.swift`: `.transparentOverPhotoBar()` with a `StationHeader`, `.legacyOpaqueNavigationBar(title:)`
for settings-like stacks, `.formSheet()` for RN form sheets; declare the screen's `.toolbar` after it. To wire a screen
in, add its case to the router's destination switch (`RouteDestination` in `App/Navigation/RouteDestination.swift`,
presented from `RootView.swift`).
