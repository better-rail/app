import { expect, test } from "bun:test"
import { RAIL_LINES as SERVER_LINES } from "../../../apps/api/src/status/lines"
import { RAIL_LINE_IDS, RAIL_LINES, getRailLine } from "./lines"

test("the catalogue matches the server's: ids, badges, colours, names and corridors", () => {
  const pick = (line: (typeof RAIL_LINES)[number] | (typeof SERVER_LINES)[number]) => ({
    id: line.id,
    badge: line.badge,
    color: line.color,
    textColor: line.textColor,
    badgeStyle: line.badgeStyle,
    name: { he: line.name.he, en: line.name.en },
    stationIds: line.stationIds,
  })
  expect(RAIL_LINES.map(pick)).toEqual(SERVER_LINES.map(pick))
})

test("every line has a name in every language and a badge colour, and is found by id", () => {
  for (const line of RAIL_LINES) {
    for (const locale of ["he", "en", "ar", "ru"] as const) expect(line.name[locale].length).toBeGreaterThan(0)
    expect(line.color).toMatch(/^#[0-9A-F]{6}$/)
    expect(line.textColor).toMatch(/^#[0-9A-F]{6}$/)
    expect(getRailLine(line.id)).toBe(line)
  }
  expect(new Set(RAIL_LINE_IDS).size).toBe(RAIL_LINES.length)
  expect(getRailLine("99")).toBeUndefined()
})
