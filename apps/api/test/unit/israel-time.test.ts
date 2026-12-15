import { describe, expect, it } from "bun:test"
import { israelDateAndHour, israelEpoch } from "../../src/utils/israel-time"

describe("israelDateAndHour", () => {
  it("reads a naive value as written, with or without a time, seconds or fraction", () => {
    expect(israelDateAndHour("2026-12-15T14:30:00")).toEqual({ date: "2026-12-15", hour: "14:30" })
    expect(israelDateAndHour("2026-12-15")).toEqual({ date: "2026-12-15", hour: "00:00" })
    expect(israelDateAndHour("2026-12-15T14:30")).toEqual({ date: "2026-12-15", hour: "14:30" })
    expect(israelDateAndHour("2026-12-15 14:30:00")).toEqual({ date: "2026-12-15", hour: "14:30" })
    expect(israelDateAndHour("2026-12-15T14:30:45.123")).toEqual({ date: "2026-12-15", hour: "14:30" })
    expect(israelDateAndHour("  2026-12-15T14:30  ")).toEqual({ date: "2026-12-15", hour: "14:30" })
  })

  it("converts a zoned value to Israel's clock", () => {
    // Winter (UTC+2).
    expect(israelDateAndHour("2026-12-15T12:30:00Z")).toEqual({ date: "2026-12-15", hour: "14:30" })
    expect(israelDateAndHour("2026-12-15T23:30:00Z")).toEqual({ date: "2026-12-16", hour: "01:30" })
    expect(israelDateAndHour("2026-12-15T14:30:00+01:00")).toEqual({ date: "2026-12-15", hour: "15:30" })
    // Summer (UTC+3).
    expect(israelDateAndHour("2026-07-01T11:30:00Z")).toEqual({ date: "2026-07-01", hour: "14:30" })
  })

  it("follows the DST switch for a zoned value", () => {
    // Israel moves to summer time on Friday 2026-03-27 at 02:00 (UTC+2 → UTC+3).
    expect(israelDateAndHour("2026-03-26T23:59:00Z")).toEqual({ date: "2026-03-27", hour: "01:59" })
    expect(israelDateAndHour("2026-03-27T00:00:00Z")).toEqual({ date: "2026-03-27", hour: "03:00" })
    // And back on Sunday 2026-10-25 at 02:00 (UTC+3 → UTC+2).
    expect(israelDateAndHour("2026-10-24T22:59:00Z")).toEqual({ date: "2026-10-25", hour: "01:59" })
    expect(israelDateAndHour("2026-10-25T00:00:00Z")).toEqual({ date: "2026-10-25", hour: "02:00" })
  })
})

describe("israelEpoch", () => {
  it("reads every naive form as Israel wall-clock time", () => {
    const winter = Date.parse("2026-12-15T12:30:00Z")
    expect(israelEpoch("2026-12-15T14:30:00")).toBe(winter)
    expect(israelEpoch("2026-12-15T14:30")).toBe(winter)
    expect(israelEpoch("2026-12-15 14:30:00")).toBe(winter)
    expect(israelEpoch("2026-12-15")).toBe(Date.parse("2026-12-14T22:00:00Z"))
    expect(israelEpoch("2026-07-01T14:30")).toBe(Date.parse("2026-07-01T11:30:00Z"))
  })

  it("takes a zoned value as the instant it names", () => {
    expect(israelEpoch("2026-12-15T14:30:00Z")).toBe(Date.parse("2026-12-15T14:30:00Z"))
    expect(israelEpoch("2026-12-15T14:30:00+01:00")).toBe(Date.parse("2026-12-15T13:30:00Z"))
  })
})
