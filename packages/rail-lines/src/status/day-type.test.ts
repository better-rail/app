import { describe, expect, test } from "bun:test"
import { dayTypeForLine, dayTypeForStation } from "./day-type"

// Local wall-clock times, as the app reads them.
const WEDNESDAY_NOON = new Date("2026-09-09T12:00:00")
const FRIDAY_NOON = new Date("2026-09-11T12:00:00")
const THURSDAY_NIGHT = new Date("2026-09-10T01:00:00")

describe("the day's timetable a line or station is shown on", () => {
  test("today's when the line runs today", () => {
    expect(dayTypeForLine("1", WEDNESDAY_NOON)).toBe("weekday")
    expect(dayTypeForLine("1", FRIDAY_NOON)).toBe("weekend")
    expect(dayTypeForLine("7", THURSDAY_NIGHT)).toBe("night")
  })

  test("else the first day type the line runs on", () => {
    // The Hadera East line runs on weekdays only, and none of the night trains are line 3.
    expect(dayTypeForLine("12", FRIDAY_NOON)).toBe("weekday")
    expect(dayTypeForLine("3", THURSDAY_NIGHT)).toBe("weekday")
    // An unknown line keeps today's.
    expect(dayTypeForLine("99", FRIDAY_NOON)).toBe("weekend")
  })

  test("a station follows the lines calling there", () => {
    expect(dayTypeForStation("3700", FRIDAY_NOON)).toBe("weekend")
    // Hadera East: only the weekday line 8 (catalogue id 12) calls.
    expect(dayTypeForStation("3900", FRIDAY_NOON)).toBe("weekday")
    // Bet Yehoshu'a: the night trains run through, so by night it shows the weekday map.
    expect(dayTypeForStation("3400", THURSDAY_NIGHT)).toBe("weekday")
    expect(dayTypeForStation("3700", THURSDAY_NIGHT)).toBe("night")
  })
})
