# Better Rail — native Android (Kotlin + Jetpack Compose)

Milestone 1 of the native rewrite. The React Native app in `apps/mobile` stays the source of truth for data, strings and theme tokens.

## Build

```sh
cd apps/android
./gradlew :app:assembleDebug        # debug installs as com.betterrail.compose, next to the RN app
./gradlew :app:testDebugUnitTest
```

JDK 21 and the Android SDK (platform 37.2) are required; `local.properties` points at the SDK.

## Release

Play builds are signed with the RN app's upload key (EAS's `com.betterrail` production keystore), so they install as an
update over it. Put the key in the gitignored `release-signing/` folder (chmod 700, files 600):

- `release-signing/upload-keystore.jks`
- `release-signing/release-signing.properties` with `storeFile=upload-keystore.jks`, `storePassword`, `keyAlias`, `keyPassword`

On CI, set the same four as Gradle properties (`betterRail.releaseStoreFile`, `betterRail.releaseStorePassword`,
`betterRail.releaseKeyAlias`, `betterRail.releaseKeyPassword`) or environment variables (`BETTER_RAIL_RELEASE_STORE_FILE`,
`…_STORE_PASSWORD`, `…_KEY_ALIAS`, `…_KEY_PASSWORD`); a relative store path resolves against `release-signing/`. Without
them every release task fails; nothing falls back to the debug key. Release also needs `app/google-services.json` (with the
`com.betterrail` client) and `telemetry.properties`.

```sh
./gradlew :app:bundleRelease                                 # -PbetterRail.versionCode=<n> to override the default
```

- AAB: `app/build/outputs/bundle/release/app-release.aab` (upload this to Play)
- R8 mapping: `app/build/outputs/mapping/release/mapping.txt` (Play also gets it inside the AAB)
- Sentry mapping id: `app/build/outputs/sentry/release/proguard-uuid.txt`, packaged as `assets/sentry-debug-meta.properties`;
  a new one whenever R8 writes a new mapping (or this build script changes)

`versionCode` must be higher than any build already on Play, including the RN app's. EAS owns the counter
(`appVersionSource: remote`): store builds take the next one from EAS (below). For a build by hand, use one above
`eas build:version:get -p android`, and after uploading it raise EAS's counter to that code (`eas build:version:set -p
android`) so an EAS build can't reuse it.

### EAS Build

The `production` profile in `apps/mobile/eas.json` builds this project for Android (iOS stays the RN app), so the store
release workflow (`eas build --platform all --profile production --auto-submit`) ships it to Play's internal track. The
steps are in `apps/mobile/.eas/build/native-android.yml`: JDK 21 and platform 37.2 if the image lacks them, the
generator, then `bundleRelease` with EAS's next `versionCode` (`versionName` stays the one in `app/build.gradle.kts`)
and the `com.betterrail` upload keystore from EAS credentials. It needs these EAS environment variables (production):

- `GOOGLE_SERVICES_JSON`: the RN build's Firebase file (it has the `com.betterrail` client)
- `EXPO_PUBLIC_POSTHOG_API_KEY`: the RN app's PostHog key, which this app shares
- `ANDROID_SENTRY_DSN`: the DSN of Sentry project `android`
- `SENTRY_AUTH_TOKEN`: uploads the R8 mapping; it needs access to project `android`

The licensed fonts come from `apps/mobile/assets/fonts/licensed/` (the release workflow puts them there) or this app's
`app/licensed-fonts/licensed/`; the build fails without them, like the RN one.

### R8 mapping in Sentry

`bundleRelease` and `assembleRelease` end with `:app:uploadSentryMappingRelease`, which zips the mapping as
`proguard/<id>.txt` and posts it to Sentry's debug-files endpoint (sentry-cli's chunked upload fails on a mapping this
size). It fails the build on any answer other than Sentry storing a proguard file with that id and the mapping's size,
and when the AAB/APK it checks doesn't carry that id. Run on its own, it uploads the current mapping and checks every
AAB/APK on disk.

- Token: `SENTRY_AUTH_TOKEN` or `-PbetterRail.sentryAuthToken`, else `sentry auth token` from a logged-in `sentry` CLI
  (`-PbetterRail.sentryCli=<path>`, or `none` to require the variable). Without one the release build fails before R8.
- `-PbetterRail.skipSentryUpload=true`: no upload and no token needed, for builds that won't ship.
- `-PbetterRail.sentryUploadDryRun=true`: everything except the POST.
- `betterRail.sentryUrl` (`https://us.sentry.io`), `betterRail.sentryOrg` (`better-rail`), `betterRail.sentryProject`
  (`android`).

## Train and station pictures

The trains on the trip screen aren't in this repo or in the APK. The app downloads them after it starts, about 1 MB for the way
its language runs, from `https://assets.better-rail.co.il/trains/` (`data/trainpictures`), and keeps them in its files. Until a
train's pictures are there, its card has the text alone. They are made in and published from the private `better-rail/train-models`
repo, and a changed picture needs no release. A new car or locomotive does: its picture's name goes in `CarArt`.

The buildings of some stations on the service status map come the same way (`data/pictures/StationPictures.kt`), about 5.3 MB from
`https://assets.better-rail.co.il/stations/`. Until a station's are there, it has its ring and name as any other. What each picture
covers of the ground is in `StationHalls.kt` and `StationModels.kt`, so a new station needs a release.

## Generated sources

`scripts/generate.ts` reads the RN sources and writes the output below. Text output (strings, Kotlin, `stations.json`) is checked in; the binary copies (station photos, fonts, art, icons) are gitignored, so run the generator once after cloning:

| Source | Output |
| --- | --- |
| `packages/stations` (+ photos) | `app/src/main/assets/stations.json`, `assets/stations/*` |
| `packages/catalogue/manifest.json` | `app/src/main/assets/catalogue-manifest.json`: the versions of the stations and lines the app ships, which it then keeps up to date from the server (`packages/catalogue/README.md`) |
| `packages/catalogue/status-map.json` | `app/src/main/assets/rail-lines.json`: the lines, their service patterns and the Service Status map |
| `apps/mobile/src/i18n/{en,he,ar,ru}.json` | `res/values{,-iw,-ar,-ru}/strings_generated.xml` (`plan.leaveAt` → `R.string.plan_leaveAt`, `%{x}` → positional args in English order, `one`/`other` → plurals) |
| `apps/mobile/src/theme/accent-themes.ts` (default, Tel Aviv, Jerusalem, Haifa) | `java/com/betterrail/generated/AccentThemes.kt` |
| `apps/mobile/src/data/island-platforms.ts` | `java/com/betterrail/generated/IslandPlatforms.kt` |
| fonts, theme art, swatches, icons | `res/font`, `res/drawable-nodpi`, launcher icon |
| `apps/mobile/android-native/res` (alarm sounds, notification icon, progress icons, alarm channel and widget strings, widget picker images) | `res/raw`, `res/drawable*`, `res/values*/native_strings_generated.xml` (widget strings prefixed `widget_`) |

Strings the RN files don't have yet go in `scripts/string-overrides/{en,he,ar,ru}.json` (same key paths as
`apps/mobile/src/i18n`). An override only fills a key that is missing from that RN language file; an RN value always
wins (the generator warns about such an override). Their proper long-term home is the shared RN i18n, so iOS gets them
too; move them there and delete the override once that's possible.

Run from the repo root after changing any of them:

```sh
bun apps/android/scripts/generate.ts
```

## Licensed fonts

Fontef's Tel Aviv fonts are licensed to the app only and are not in git. Copy them into the gitignored
`app/licensed-fonts/licensed/` (`TelAviv-BrutalistBold.ttf`, `TelAviv-BrutalistRegular.ttf`, `TelAviv-ModernistRegular.ttf`);
without them the Tel Aviv theme falls back to Heebo Bold.

## Push (Firebase)

Firebase is optional at build time. Put the project's `google-services.json` (with clients for the package names you build:
`com.betterrail`, `com.betterrail.compose`, `com.betterrail.composerel`) at `app/google-services.json`; it's gitignored.
Without it the app builds and runs with push disabled and logs `Push disabled: built without a Firebase config for this
package`. A variant whose package the file has no client for (e.g. the RN project's file, which only lists `com.betterrail`)
builds without Firebase the same way.

## In-place upgrade test

`-PbetterRail.upgradeTest=true` makes the debug build install over an RN build: package `com.betterrail` (no suffix),
signed with the RN build's key. Point `betterRail.upgradeKeystore` at that keystore (absolute path) with `-P…` or in the
gitignored `upgrade-test.properties`; the password and alias default to the standard debug keystore's.

```sh
./gradlew :app:assembleDebug -PbetterRail.upgradeTest=true -Pksp.incremental=false
adb install -r app/build/outputs/apk/debug/app-debug.apk   # never uninstall first: that deletes the RN data
```

`-Pksp.incremental=false` avoids a KSP snapshot error when switching between this and the normal debug build.

## Pre-upload check: a real live ride on a minified build

The qa build is R8-minified like release, but its package (`com.betterrail.composerel`) has no Firebase client, so it
can't get a push token and can't start a live ride. Before uploading to Play, build it as `com.betterrail` instead, which
picks up the production Firebase client, and start a real ride:

```sh
./gradlew :app:assembleQa -PbetterRail.releaseLike=true -Pksp.incremental=false
adb -s <emulator> install app/build/outputs/apk/qa/app-qa.apk
```

Use a device or emulator (with Google Play services) without a Play-installed Better Rail: the APK is debug-signed, so it
can't install over one. Open a train leaving within the hour, start the ride, and check logcat for `I Push: Push
live-ride`; stop it and check for `I EndRide: DELETE /ride 200`. It doesn't cover what only Play's build has: the Play
app-signing certificate (Firebase API-key restrictions by SHA-1) and the uploaded AAB itself.

## Analytics, feature flags and crash reports

PostHog (EU) and Sentry run only in release/QA builds that were given a key: set `betterRail.posthogApiKey` and
`betterRail.sentryDsn` as Gradle properties (`-P…` or `~/.gradle/gradle.properties`) or in the gitignored
`apps/android/telemetry.properties`. Without them, and always in debug builds, nothing is sent and the feature flags
(`jerusalem-vouchers`, `force-app-update`, `show-train-info-prompt`) keep their defaults. The RN app's PostHog id
(`.posthog-rn.json`, imported with the legacy data) becomes the native anonymous id, so the person carries over.

## Live ride state

The active ride's id and route live in the default SharedPreferences (`<package>_preferences`: `rideId`, `rideRoute`,
`apiBaseUrl`, `nativelyStoppedRideId`), the same keys the RN app and the notification's receivers use, so a ride started
before the upgrade keeps working. The arrival alarm's device state is the `arrival_alarm` SharedPreferences; the rest of
the ride (ride count, chosen alarm stops, …) is the `ride` DataStore.

## Home-screen widgets

The three widgets are Glance widgets (`widget/`). Their receivers (`com.betterrail.widget.ModernCompactWidget{2x2,4x2,4x3}Provider`),
config activities (`CompactWidget{2x2,4x2,4x3}ConfigActivity`) and `appwidget-provider` files keep the RN names and sizes, and each
widget's route stays in the RN widget's `widget_preferences` DataStore (`origin_id_<id>`, `destination_id_<id>`, …) with the
reversal flag in the `widget_route_state` SharedPreferences, so widgets placed before the upgrade keep working. Schedules come
from the app's `RouteApi` and are kept in the `widget_schedules` store; WorkManager refreshes them every 30 minutes (fetching
those older than an hour) and redraws once more when the shown train leaves. The RN widget's Room database, display and
navigation preferences and its once-a-minute alarm are removed on launch. Glance text can't use a bundled font, so the widgets
use the system font where the RN widgets used Heebo. "Delete all data" clears the widgets' routes (placed widgets ask for a
route again) and the favorites' launcher shortcuts.

Links the app opens: `betterrail://modern_widget2x2|4x2|4x3?originId=&destinationId=` and `widget://…` (a widget's route
list at "now"), `betterrail://liveactivity` and `liveactivity://` (the ride in progress), better-rail.co.il routes pages, and
favorite-route shortcuts, including those the RN app published (`com.react_native_shortcuts.action.SHORTCUT`).

## Debug builds

- `adb shell setprop debug.betterrail.quiet 1`: no haptics, the arrival alarm shows without sound or vibration, sound
  previews play silently, and notifications post on silent `*-quiet` copies of their channels. Release ignores it.
- `adb shell setprop debug.betterrail.localrides 1`: rides start and end without the ride server (ids `debug-local-…`),
  so a real search result can be ridden without a push token.
- `adb shell setprop debug.betterrail.fakevouchers 1`: the Jerusalem voucher flow runs against an in-app fake, so no
  SMS is sent and no seat is reserved. The code is `12345` (`99999` expires the sign-in, a phone ending in `0000` fails).
- `adb shell setprop debug.betterrail.flags "show-train-info-prompt=true;jerusalem-vouchers=true"`: feature flags as if
  PostHog sent them (`force-app-update=9.0.0` sets the minimum version). Once any flag is set, a missing one reads false.
- Feed a data message to the push handler (debug only; the receiver requires the shell's DUMP permission):

  ```sh
  adb shell "am broadcast -a com.betterrail.debug.PUSH -n com.betterrail.compose/com.betterrail.debug.DebugPushReceiver \
    --es json '{\"type\":\"live-ride\",\"status\":\"inTransit\",\"delay\":\"3\",\"nextStationId\":\"3700\"}'"
  ```

  Values are strings, as FCM sends them; nested objects (`alert`, `stops`) are JSON text.

Restart the app after changing a property.
