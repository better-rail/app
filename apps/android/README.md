# Better Rail — native Android (Kotlin + Jetpack Compose)

Milestone 1 of the native rewrite. The React Native app in `apps/mobile` stays the source of truth for data, strings and theme tokens.

## Build

```sh
cd apps/android
./gradlew :app:assembleDebug        # debug installs as com.betterrail.compose, next to the RN app
./gradlew :app:testDebugUnitTest
```

JDK 21 and the Android SDK (platform 37.2) are required; `local.properties` points at the SDK.

## Generated sources

`scripts/generate.ts` reads the RN sources and writes the output below. Text output (strings, Kotlin, `stations.json`) is checked in; the binary copies (station photos, fonts, art, icons) are gitignored, so run the generator once after cloning:

| Source | Output |
| --- | --- |
| `packages/stations` (+ photos) | `app/src/main/assets/stations.json`, `assets/stations/*` |
| `apps/mobile/src/i18n/{en,he,ar,ru}.json` | `res/values{,-iw,-ar,-ru}/strings_generated.xml` (`plan.leaveAt` → `R.string.plan_leaveAt`, `%{x}` → positional args in English order, `one`/`other` → plurals) |
| `apps/mobile/src/theme/accent-themes.ts` (default, Tel Aviv, Jerusalem, Haifa) | `java/com/betterrail/generated/AccentThemes.kt` |
| `apps/mobile/src/data/island-platforms.ts` | `java/com/betterrail/generated/IslandPlatforms.kt` |
| fonts, theme art, swatches, icons | `res/font`, `res/drawable-nodpi`, launcher icon |

Run from the repo root after changing any of them:

```sh
bun apps/android/scripts/generate.ts
```

## Licensed fonts

Fontef's Tel Aviv fonts are licensed to the app only and are not in git. Copy them into the gitignored
`app/licensed-fonts/licensed/` (`TelAviv-BrutalistBold.ttf`, `TelAviv-BrutalistRegular.ttf`, `TelAviv-ModernistRegular.ttf`);
without them the Tel Aviv theme falls back to Heebo Bold.

## Debug quiet mode

`adb shell setprop debug.betterrail.quiet 1` silences all haptics (and future sound) in debug builds; release ignores it.
