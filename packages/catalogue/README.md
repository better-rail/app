# The railway catalogue

The stations, the lines and the tracks, as one set of files the API serves and the apps ship a copy of. Israel Railways
changes them a few times a year (a line gets a new end, a station opens), and the apps learn of it from the server
instead of from a store release.

`bun packages/catalogue/scripts/build.ts` (from the repository root) writes, beside this file:

| Part           | File                             | From                                                                                                     |
| -------------- | -------------------------------- | -------------------------------------------------------------------------------------------------------- |
| `stations`     | `stations.json`                  | `packages/stations`                                                                                      |
| `lines`        | `lines.json`                     | `apps/mobile/src/data/rail-lines.ts`, `rail-service-patterns.ts`, the server's retired lines             |
| `network`      | `packages/railways/network.json` | the tracks, as they are                                                                                  |
| `serviceLines` | `packages/railways/lines.json`   | the lines' paths over those tracks, as they are                                                          |
| `statusMap`    | `status-map.json`                | `scripts/status-map.ts`: the lines again, with the Service Status map as `rail-map-model.ts` lays it out |

and `manifest.json`: `{ schemaVersion, parts: { <part>: { version } } }`. A part's version is a hash of its
content, and to an app nothing but a name: it downloads a part when the server's version differs from the one it holds.

The files are committed. The API's tests fail while they are behind their sources, or while an app's copy is behind them
(`apps/api/test/unit/catalogue.test.ts`).

## How it reaches an app

- The API serves the manifest at `GET /api/v1/catalogue` and a part at `GET /api/v1/catalogue/:part?v=<version>`
  (`apps/api/src/routes/catalogue.ts`). Deploying the API is what publishes a change.
- The iOS app ships every part but `statusMap`, which it has no use for: it draws the lines over the tracks
  (`bun apps/ios/scripts/generate.ts` copies them). It asks for the manifest when it opens and when it comes back to
  the foreground. Parts that changed are downloaded together, checked by reading them, kept in the App Group (so the
  widgets read them too) and put in use at once (`BetterRailKit/Catalogue`). A part that doesn't read is left alone;
  the tracks and the lines' paths are taken as a pair or not at all. The watch app keeps the catalogue it shipped with.
- The Android app ships `stations` and `statusMap` (`bun apps/android/scripts/generate.ts` copies them; the map lands
  as `assets/rail-lines.json`) and refreshes them the same way (`data/catalogue`). It draws the map as it comes, down to
  the order of the lanes, so a line that moves or a new one needs no release. The route map's tracks are still the ones
  it ships.
- A download counts while the app ships the part it was downloaded over. After an app update the shipped part is no
  older than the download, so it is used until the server is asked again.

A station's photo ships with the app. A station the app has no photo for shows none until the next release.

## Changing the shape of a part

Apps in the field read the parts as they are today. Adding a field is safe: they ignore what they don't know. Anything
an older app could not read (a field removed or given another meaning) needs `SCHEMA_VERSION` raised in `build.ts` and
the readers updated first: an app leaves a catalogue with a higher schema version than its own alone, and keeps what
it has.

## Retiring a line

A line's id is what riders' station alerts are limited to, on the device and on the server. When a line leaves the
catalogue, name the lines that took over in `RETIRED_RAIL_LINES` (`apps/api/src/status/lines.ts`):

```ts
export const RETIRED_RAIL_LINES = { "5": ["51", "52"] }
```

The server then reads a subscription for line 5 at a station as the successors that call there (`linesInForce`), and
the app rewrites the rider's followed stations the same way once it has the new catalogue. With no successor at the
station the alert falls back to every line there, so a followed station never goes quiet. A link that names the
retired line opens the first line that took over.

A line whose route or name changes keeps its id and needs none of this.
