import { describe, expect, test } from "bun:test"
import {
  askTime,
  badgeColors,
  inlineBuses,
  myLines,
  searchBuses,
  stopSections,
  toggleSaved,
  type SavedBusLine,
  type StationBuses,
} from "./buses"
// The server's answer for Hadera West (apps/api `station-buses.test.ts`), with a second stop that line 20 also leaves
// from. The iOS and Android tests read the same file.
import fixture from "./buses.fixture.json"

const buses = fixture as StationBuses

const line20: SavedBusLine = { id: "3:20:2", line: "20", destination: "מתחם אנרג'י" }
const line63: SavedBusLine = { id: "18:63:2", line: "63", destination: "מסוף חריש/הורדה" }
const line99: SavedBusLine = { id: "3:99:1", line: "99", destination: "חיפה" }

describe("stopSections", () => {
  test("groups each stop's lines by next departure", () => {
    const sections = stopSections(buses)
    expect(sections.map((section) => section.stop.code)).toEqual(["42220", "42221"])
    expect(sections[0].lines.map((line) => line.line)).toEqual(["60א", "52", "20", "63", "8א", "8", "15", "22"])
    const twenty = sections[0].lines[2]
    expect(twenty.departures.map((departure) => departure.time)).toEqual([1797597720000, 1797598920000])
    expect(twenty.color).toMatch(/^#[0-9A-F]{6}$/)
    expect(sections[1].lines.map((line) => line.id)).toEqual(["3:20:2"])
  })

  test("skips a stop without departures", () => {
    const quiet = { ...buses, departures: buses.departures.filter((departure) => departure.stopCode === "42220") }
    expect(stopSections(quiet).map((section) => section.stop.code)).toEqual(["42220"])
  })
})

describe("myLines", () => {
  test("lists each line from its nearest stop, idle lines last", () => {
    const lines = myLines(buses, [line99, line63, line20])
    expect(lines.map((line) => line.line)).toEqual(["20", "63", "99"])
    // Line 20 also calls at the farther stop, six minutes before: the same bus isn't counted twice
    expect(lines[0].stopCode).toBe("42220")
    expect(lines[0].departures.map((departure) => departure.time)).toEqual([1797597720000, 1797598920000])
    expect(lines[2]).toEqual({
      id: "3:99:1",
      line: "99",
      operator: null,
      color: null,
      destination: "חיפה",
      stopCode: "",
      departures: [],
    })
  })

  test("falls back to a stop the server didn't list", () => {
    const unlisted = { ...buses, stops: buses.stops.filter((stop) => stop.code !== "42220") }
    const lines = myLines(unlisted, [line63, line20])
    expect(lines.map((line) => line.stopCode)).toEqual(["42221", "42220"])
    expect(lines[0].departures.map((departure) => departure.time)).toEqual([1797597360000])
  })

  test("keeps the saved order of lines leaving the same minute", () => {
    const line52: SavedBusLine = { id: "18:52:2", line: "52", destination: "" }
    // 52 now leaves with the 20, at 14:42
    const tied = {
      ...buses,
      departures: buses.departures.map((d) => (d.lineId === line52.id ? { ...d, time: 1797597720000 } : d)),
    }
    expect(myLines(tied, [line20, line52]).map((line) => line.line)).toEqual(["20", "52"])
    expect(myLines(tied, [line52, line20]).map((line) => line.line)).toEqual(["52", "20"])
  })

  test("are all idle without an answer", () => {
    const lines = myLines(null, [line63, line20])
    expect(lines.map((line) => line.line)).toEqual(["63", "20"])
    expect(lines.every((line) => line.departures.length === 0)).toBe(true)
  })
})

test("toggleSaved adds at the end and removes", () => {
  const sixtyThree = stopSections(buses)[0].lines[3]
  expect(toggleSaved([line20], sixtyThree)).toEqual([line20, line63])
  expect(toggleSaved([line20, line63], sixtyThree)).toEqual([line20])
})

test("askTime skips long-past and far-future arrivals", () => {
  const now = 1_797_590_000_000
  const minute = 60_000
  expect(askTime(now + 20 * minute, now)).toBe(now + 20 * minute)
  expect(askTime(now - 30 * minute, now)).toBe(now - 30 * minute)
  expect(askTime(now - 31 * minute, now)).toBeNull()
  expect(askTime(now + 24 * 60 * minute, now)).not.toBeNull()
  expect(askTime(now + 24 * 60 * minute + 1, now)).toBeNull()
})

describe("inlineBuses", () => {
  const empty: StationBuses = { stationId: 3100, time: 0, stops: [], departures: [] }

  test("asks the rider to choose before listing lines", () => {
    expect(inlineBuses(null, [])).toEqual({ kind: "hidden" })
    expect(inlineBuses(null, [line20])).toEqual({ kind: "hidden" })
    expect(inlineBuses(empty, [])).toEqual({ kind: "hidden" })
    // No times at all, as for a train hours ahead: nothing to say about the rider's lines
    expect(inlineBuses(empty, [line20])).toEqual({ kind: "hidden" })
    expect(inlineBuses(buses, [])).toEqual({ kind: "prompt" })
  })

  test("lists the rider's lines with their next departure", () => {
    const state = inlineBuses(buses, [line63, line99, line20])
    expect(state.kind).toBe("lines")
    if (state.kind !== "lines") return
    expect(state.chips.map((chip) => [chip.line, chip.time, chip.live])).toEqual([
      ["20", 1797597720000, true],
      ["63", 1797597900000, false],
    ])
    expect(inlineBuses(buses, [line99])).toEqual({ kind: "noDepartures" })
  })

  test("lists at most six", () => {
    const all = stopSections(buses)[0].lines.map((line) => ({ id: line.id, line: line.line, destination: line.destination }))
    const state = inlineBuses(buses, all)
    expect(state.kind === "lines" && state.chips.map((chip) => chip.line)).toEqual(["60א", "52", "20", "63", "8א", "8"])
  })
})

test("searchBuses finds lines by number, destination or operator", () => {
  const lines = (query: string) =>
    stopSections(searchBuses(buses, query)).flatMap((section) => section.lines.map((line) => line.line))
  // A number matches from its start: 8 and 8א, not 18 or 28
  expect(lines("8")).toEqual(["8א", "8"])
  expect(lines(" 60 ")).toEqual(["60א"])
  expect(lines("2")).toEqual(["20", "22", "20"])
  expect(lines("חריש")).toEqual(["63"])
  expect(lines("קווים")).toEqual(["60א", "52", "63"])
  expect(lines("999")).toEqual([])
  expect(searchBuses(buses, "  ")).toBe(buses)
})

test("badgeColors picks text that reads on the operator's colour", () => {
  expect(badgeColors("#03296A")).toEqual({ background: "#03296A", text: "#ffffff" })
  expect(badgeColors("#A4CE4D")).toEqual({ background: "#A4CE4D", text: "#000000" })
  expect(badgeColors(null)).toBeNull()
  expect(badgeColors("blue")).toBeNull()
})
