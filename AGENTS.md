# Agent notes

## Pull request titles

Use Conventional Commits for PR titles, for example `perf(android): smooth route transitions and preload results`.

## Change the native apps, not React Native

`apps/ios` (native SwiftUI) and `apps/android` (native Kotlin + Compose) are rewrites of the React Native app in `apps/mobile`, which they replace. A change to app behavior goes into `apps/ios` and `apps/android` together, unless the request explicitly says otherwise:

- Don't change `apps/mobile`, including `apps/mobile/targets`, unless the request explicitly asks for an RN change. New features are reserved for the native apps.
- Keep the two native apps in step: a fix or feature in one goes into the other, usually in the Kotlin or Swift file that mirrors it (their doc comments name the RN source they were ported from).
- Port the tests along with the logic (`./gradlew :app:testDebugUnitTest` in `apps/android`, `swift test` in `apps/ios/Packages/BetterRailKit`).
- `apps/mobile` stays the read-only source of stations, strings and theme tokens, which reach the native apps through their generators (`bun apps/android/scripts/generate.ts`, `bun apps/ios/scripts/generate.ts`). Strings that exist only in the native apps go in their own native catalogs, never in `apps/mobile` i18n.

## iOS builds go through slot.sh

Every iOS build, test and simulator run (`xcodebuild`, `swift build`, `swift test`, `simctl`) goes through `apps/ios/scripts/slot.sh build -- …` or `slot.sh sim -- …`, a machine-wide queue shared by all worktrees. See `apps/ios/README.md`.

## Delete build output when an agent worktree is done

An agent working in its own worktree (`.claude/worktrees/agent-*`) deletes that worktree's build output once its last build and test have run, before it reports back: `rm -rf apps/ios/.build apps/android/app/build apps/android/build apps/android/.gradle`. Each worktree's `apps/ios/.build` grows to 5–15 GB, and a day of parallel agents filled the disk. The worktree and its commits stay; only the build caches go.
