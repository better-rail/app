import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { PLACED_LABELS_JSON, buildPlacedLabelsJson } from "../scripts/placed-labels"

test("test-fixtures/placed-labels.json is up to date (run `bun scripts/placed-labels.ts` in packages/rail-lines)", () => {
  expect(readFileSync(PLACED_LABELS_JSON, "utf8")).toBe(buildPlacedLabelsJson())
})

test("the fixture places every station's name on every map, in each language", () => {
  const fixture = JSON.parse(readFileSync(PLACED_LABELS_JSON, "utf8"))
  const railLines = JSON.parse(readFileSync(new URL("../rail-lines.json", import.meta.url), "utf8"))
  for (const dayType of railLines.dayTypes) {
    const stations = railLines.maps[dayType].labels.map((l: { stationId: string }) => l.stationId).sort()
    for (const language of ["he", "en"]) {
      const placed = fixture.placements[dayType][language]
      expect(placed.labels.map((l: { stationId: string }) => l.stationId).sort()).toEqual(stations)
      expect(placed.frames.length).toBeGreaterThan(0)
    }
  }
})
