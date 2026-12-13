import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"
import { RAIL_LINES_JSON, buildRailLinesJson } from "../scripts/export"
import { RAIL_LINES } from "./lines"
import { buildRailMapModel } from "./map-model"
import { DAY_TYPES } from "./service-patterns"

const checkedIn = readFileSync(RAIL_LINES_JSON, "utf8")

test("rail-lines.json is up to date (run `bun run generate` in packages/rail-lines)", () => {
  expect(checkedIn).toBe(buildRailLinesJson())
})

test("the native apps' copies are up to date (run their generators: bun apps/{ios,android}/scripts/generate.ts)", () => {
  const root = join(import.meta.dir, "../../..")
  for (const copy of [
    "apps/ios/Packages/BetterRailKit/Sources/BetterRailKit/Resources/rail-lines.json",
    "apps/android/app/src/main/assets/rail-lines.json",
  ]) {
    expect(readFileSync(join(root, copy), "utf8"), copy).toBe(checkedIn)
  }
})

test("rail-lines.json has every line, and a map per day type that matches the model", () => {
  const json = JSON.parse(checkedIn)
  expect(json.lines.map((l: { id: string }) => l.id)).toEqual(RAIL_LINES.map((l) => l.id))
  expect(Object.keys(json.maps)).toEqual(DAY_TYPES)
  for (const dayType of DAY_TYPES) {
    const model = buildRailMapModel(dayType)
    const map = json.maps[dayType]
    expect(map.lines.map((l: { lineId: string }) => l.lineId)).toEqual(model.lines.map((l) => l.lineId))
    expect(map.marks.length).toBe(model.marks.length)
    for (const [i, line] of model.lines.entries()) {
      expect(map.lines[i].d).toBe(line.d)
      expect(map.lines[i].vertices.length).toBe(line.vertices.length)
      expect(map.lines[i].offsets.length).toBe(line.vertices.length)
      expect(map.lines[i].stationIndex).toEqual(Object.fromEntries(line.stationIndex))
    }
  }
})
