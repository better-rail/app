import { describe, expect, test } from "bun:test"

import { linesInForce, RAIL_LINES, RETIRED_RAIL_LINES } from "../../src/status/lines"

// A catalogue after a change: line "5" was split into "51" (north) and "52" (south), and "9" was withdrawn.
const catalogue = {
  lines: [
    { id: "1", stationIds: ["100", "200", "300"] },
    { id: "51", stationIds: ["100", "200"] },
    { id: "52", stationIds: ["200", "300"] },
  ],
  retired: { "5": ["51", "52"], "9": [], "4": ["5"] },
}

describe("linesInForce", () => {
  test("every line stays every line, and lines still in the catalogue stay as chosen", () => {
    expect(linesInForce(null, "100", catalogue)).toBeNull()
    expect(linesInForce(["1", "51"], "100", catalogue)).toEqual(["1", "51"])
    // A line that no longer calls at the station is the rider's choice still: only retired lines are rewritten.
    expect(linesInForce(["52"], "100", catalogue)).toEqual(["52"])
  })

  test("a retired line gives way to the lines that took over and call at the station", () => {
    expect(linesInForce(["5"], "100", catalogue)).toEqual(["51"])
    expect(linesInForce(["5"], "300", catalogue)).toEqual(["52"])
    expect(linesInForce(["5"], "200", catalogue)).toEqual(["51", "52"])
    expect(linesInForce(["1", "5", "51"], "100", catalogue)).toEqual(["1", "51"])
    // A line retired twice over is followed through.
    expect(linesInForce(["4"], "300", catalogue)).toEqual(["52"])
  })

  test("with none of the chosen lines left, the station is followed on every line", () => {
    expect(linesInForce(["9"], "100", catalogue)).toBeNull()
    expect(linesInForce(["nope"], "100", catalogue)).toBeNull()
    expect(linesInForce(["1", "9"], "100", catalogue)).toEqual(["1"])
  })

  test("a table that refers back to itself ends", () => {
    const looping = { lines: catalogue.lines, retired: { a: ["b"], b: ["a", "1"] } }
    expect(linesInForce(["a"], "100", looping)).toEqual(["1"])
  })

  test("the catalogue's own table only names lines it has, and none it still runs", () => {
    const ids = new Set<string>(RAIL_LINES.map((line) => line.id))
    for (const [retired, successors] of Object.entries(RETIRED_RAIL_LINES)) {
      expect(ids.has(retired)).toBe(false)
      for (const successor of successors) expect(ids.has(successor)).toBe(true)
    }
    expect(linesInForce(["1"], "3700")).toEqual(["1"])
  })
})
