# Agent notes

## Keep the two Android apps in step

`apps/android` (native Kotlin + Compose) is a rewrite of the React Native app in `apps/mobile`, which still ships on iOS and is the source of truth for data, strings and theme tokens. A change to app behavior goes into both:

- A change in `apps/mobile` that affects Android users (route search, list, route details, rides, settings, strings) needs the matching change in `apps/android`, usually in the Kotlin file that mirrors the RN one (its doc comments name the RN source, e.g. `RouteLogic.kt` ↔ `search-routes.ts`, `route-list-query.ts`).
- A change in `apps/android` that fixes or changes shared behavior goes back into `apps/mobile` too.
- Port the tests along with the logic (`bun test` in `apps/mobile`, `./gradlew :app:testDebugUnitTest` in `apps/android`).
