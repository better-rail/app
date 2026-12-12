# Agent notes

## Keep the three apps in step

`apps/android` (native Kotlin + Compose) and `apps/ios` (native SwiftUI, in progress) are rewrites of the React Native app in `apps/mobile`, which still ships on iOS and is the source of truth for data, strings and theme tokens. A change to app behavior goes into all three:

- A change in `apps/mobile` (route search, list, route details, rides, settings, strings) needs the matching change in `apps/android` and `apps/ios`, usually in the Kotlin or Swift file that mirrors the RN one (its doc comments name the RN source, e.g. `RouteLogic.kt` ↔ `search-routes.ts`, `route-list-query.ts`; `RouteNormalization.swift` ↔ `route-api.ts`).
- A change in `apps/android` or `apps/ios` that fixes or changes shared behavior goes back into `apps/mobile` and the other native app too.
- `apps/mobile/targets` (widget, Live Activity, StationIntent, notification service, watch) stays the shipping copy of the Apple targets until the native app ships; `apps/ios/Targets` holds their move onto `BetterRailKit`. A fix in one goes into the other in the same PR.
- Port the tests along with the logic (`bun test` in `apps/mobile`, `./gradlew :app:testDebugUnitTest` in `apps/android`, `swift test` in `apps/ios/Packages/BetterRailKit`).
- Strings, stations and theme tokens reach the native apps through their generators (`bun apps/android/scripts/generate.ts`, `bun apps/ios/scripts/generate.ts`); rerun both after changing the RN sources.

## iOS builds go through slot.sh

Every iOS build, test and simulator run (`xcodebuild`, `swift build`, `swift test`, `simctl`) goes through `apps/ios/scripts/slot.sh build -- …` or `slot.sh sim -- …`, a machine-wide queue shared by all worktrees. See `apps/ios/README.md`.

## Delete build output when an agent worktree is done

An agent working in its own worktree (`.claude/worktrees/agent-*`) deletes that worktree's build output once its last build and test have run, before it reports back: `rm -rf apps/ios/.build apps/android/app/build apps/android/build apps/android/.gradle`. Each worktree's `apps/ios/.build` grows to 5–15 GB, and a day of parallel agents filled the disk. The worktree and its commits stay; only the build caches go.
