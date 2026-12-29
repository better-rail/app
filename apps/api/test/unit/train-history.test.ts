import { describe, expect, test } from "bun:test"

import { type RecordedRun, comparableDates, historyOf } from "../../src/status/train-history"

const run = (date: string, delay: number | null, over: Partial<RecordedRun> = {}): RecordedRun => ({
  date,
  arrival: "08:51",
  delay_min: delay,
  missed: 0,
  ...over,
})
const dates = comparableDates("2026-12-29", "2026-12-29", 11)

describe("the dates a train's day compares with", () => {
  test("weekdays skip the weekend, the newest first", () => {
    expect(comparableDates("2026-12-29", "2026-12-29", 5)).toEqual([
      "2026-12-29",
      "2026-12-28",
      "2026-12-27",
      "2026-12-24",
      "2026-12-23",
    ])
  })

  test("a Friday compares with Fridays and a Saturday with Saturdays", () => {
    expect(comparableDates("2027-01-01", "2026-12-29", 2)).toEqual(["2026-12-25", "2026-12-18"])
    expect(comparableDates("2027-01-02", "2026-12-29", 2)).toEqual(["2026-12-26", "2026-12-19"])
  })
})

describe("a train's history", () => {
  test("has ten days, the oldest first, and one without a record is not known", () => {
    const history = historyOf([run("2026-12-29", 18), run("2026-12-27", 0)], "08:51", dates)
    expect(history.arrivalTime).toBe("08:51")
    expect(history.days).toHaveLength(10)
    expect(history.days.slice(-3)).toEqual([
      { date: "2026-12-27", delayMinutes: 0, cancelled: false },
      { date: "2026-12-28", delayMinutes: null, cancelled: false },
      { date: "2026-12-29", delayMinutes: 18, cancelled: false },
    ])
  })

  test("ends at the last recorded day: today's train may not have run yet", () => {
    const history = historyOf([run("2026-12-28", 2)], "08:51", dates)
    expect(history.days).toHaveLength(10)
    expect(history.days.at(-1)?.date).toBe("2026-12-28")
  })

  test("a train that didn't stop at one of the two was cancelled, unless another ran in its place", () => {
    const missed = run("2026-12-29", null, { missed: 1 })
    expect(historyOf([missed], "08:51", dates).days.at(-1)).toMatchObject({ cancelled: true, delayMinutes: null })
    expect(historyOf([missed, run("2026-12-29", 3)], "08:51", dates).days.at(-1)).toMatchObject({ cancelled: false, delayMinutes: 3 })
    expect(historyOf([missed, run("2026-12-29", null)], "08:51", dates).days.at(-1)).toMatchObject({ cancelled: false, delayMinutes: null })
  })

  test("finds a train whose arrival moved, but doesn't pick between two others", () => {
    const usual = run("2026-12-29", 1)
    expect(historyOf([usual], "09:08", dates).arrivalTime).toBe("08:51")
    expect(historyOf([usual, run("2026-12-29", 1, { arrival: "09:00" })], "09:08", dates)).toEqual({
      schemaVersion: 1,
      arrivalTime: null,
      days: [],
    })
  })
})
