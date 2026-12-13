# @better-rail/rail-lines

The Israel Railways line catalogue and the Service Status map, shared by the Better Rail apps: platform-free
TypeScript that is the reference implementation, and `rail-lines.json`, the same data and the map built per day type,
which the native apps read.

## What's here

| File                        | What                                                                                                                                                                                                              |
| --------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `src/lines.ts`              | The fourteen marketing lines: id, badge, colours, names in he/en/ar/ru and the ordered corridor of stations. The server's copy is `apps/api/src/status/lines.ts`; `lines.test.ts` checks they agree.              |
| `src/map-layout.ts`         | The map's hand-made octilinear grid: nodes, every line's route (bend points included), lane ranks and overrides, city frames, the airport's short name.                                                           |
| `src/service-patterns.ts`   | Per day type (`weekday`, `weekend`, `night`): the lines that run, and where trains may pass, end short or run through. Generated from the timetable, see `scripts/service-patterns/README.md`.                    |
| `src/map-model.ts`          | Layout + patterns → what a renderer draws: lanes with rounded path data, station marks, the names to place (`placeLabels`), and queries (`currentDayType`, `lineStretch`, `nearestStation`, `mapStationName`, …). |
| `src/map-theme.ts`          | The map's light and dark palettes.                                                                                                                                                                                |
| `src/status/`               | The Service Status screens' pure logic (station status, opening hours, the rider's lines, station alert choices, day type, text keys, a simulated snapshot) and the server contracts they read (`*.types.ts`).    |
| `scripts/export.ts`         | Writes `rail-lines.json`.                                                                                                                                                                                         |
| `scripts/placed-labels.ts`  | Writes `test-fixtures/placed-labels.json`: `placeLabels` on `rail-lines.json` with a fake text measure, per day type in he/en. The native apps' ports place their names the same way in their tests.              |
| `scripts/map-preview.ts`    | Renders a day type's map to an SVG (and an HTML page with the app's fonts) to check the layout without a device.                                                                                                  |
| `scripts/service-patterns/` | Generators for `src/service-patterns.ts` (from the GTFS feed) and the server's `through-stations.ts` (from the layout).                                                                                           |

TypeScript consumers import `@better-rail/rail-lines` (catalogue, layout, model, theme, patterns) and
`@better-rail/rail-lines/status`.

## The native apps read `rail-lines.json`

The iOS and Android apps don't re-implement the layout: they draw the model this package builds. `rail-lines.json`
(checked in, marked `generated`) holds the catalogue, the service patterns, the through stations, the map constants and
palette, and per day type the lanes, marks and label requests. Each app's generator copies it verbatim:

- iOS: `apps/ios/Packages/BetterRailKit/Sources/BetterRailKit/Resources/rail-lines.json`
- Android: `apps/android/app/src/main/assets/rail-lines.json`

What the apps still port, mirroring the tests here: `placeLabels` (it needs the platform's real text measurements),
the status helpers under `src/status/`, and the small queries (`currentDayType`, `lineStretch`, `nearestStation`,
`mapStationName`, `roundedPathD` for a stretch).

## Regenerate

After changing anything under `src/` that feeds the map or the catalogue, from the repo root:

```sh
cd packages/rail-lines && bun run generate && cd ../..
bun apps/ios/scripts/generate.ts
bun apps/android/scripts/generate.ts
```

`bun test` fails while `rail-lines.json` is stale. Check the layout with
`bun scripts/map-preview.ts /tmp/rail-map.svg en weekday light`.

## Test

```sh
bun test           # in packages/rail-lines
bun run compile    # type check
```
