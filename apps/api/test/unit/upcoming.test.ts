import { describe, expect, test } from "bun:test"

import type { AnnouncedDisruption } from "../../src/service-status/extraction"
import { upcomingMessage } from "../../src/station-alerts/message"
import { noticeEvening, touchesDays, upcomingNotice, upcomingWorks } from "../../src/station-alerts/upcoming"
import type { DayType } from "../../src/types/station-alerts"

// Line 2 (Binyamina – Ashkelon) calls at both; line 1 (Nahariya – Modi'in) too, and at night.
const HERZLIYA = "3500"
const SAVIDOR = "3700"
const LOD = "5000"
// Only the line from Lod calls here.
const RISHON = "9100"

const naive = (iso: string) => Date.parse(`${iso}Z`)
// 2026-09-10 is a Thursday.
const WED = naive("2026-09-09T20:30:00")
const THU = naive("2026-09-10T20:30:00")
const FRI = naive("2026-09-11T20:30:00")
const SAT = naive("2026-09-12T20:30:00")
const SUN = naive("2026-09-13T20:30:00")

const SUN_THU: DayType[] = ["weekday", "night"]
const FRI_SAT: DayType[] = ["weekend"]

const works = (from: string, to: string | null, extra: Partial<AnnouncedDisruption> = {}): AnnouncedDisruption => ({
  id: "announcement:abc",
  kind: "suspension",
  fromStationId: HERZLIYA,
  toStationId: SAVIDOR,
  stationIds: [],
  lineIds: [],
  windows: [{ from, to }],
  reason: { he: "עבודות תשתית", en: "Infrastructure works", ru: "Работы", ar: "أعمال" },
  alternatives: [],
  sourceIds: ["u1"],
  ...extra,
})

const notice = (
  announced: AnnouncedDisruption[],
  now: number,
  dayTypes: DayType[] | null = null,
  lineIds: string[] | null = null,
  stationId = SAVIDOR,
) => upcomingNotice(upcomingWorks(announced, now), { stationId, lineIds, dayTypes }, now)

/** The evenings, Wednesday to Sunday, on which the works are told of. */
const evenings = (announced: AnnouncedDisruption[], dayTypes: DayType[] | null) =>
  Object.entries({ WED, THU, FRI, SAT, SUN })
    .filter(([, now]) => notice(announced, now, dayTypes))
    .map(([name]) => name)

describe("when the notices go out", () => {
  test("in the evening only", () => {
    expect(noticeEvening(naive("2026-09-12T20:29:00"))).toBeUndefined()
    expect(noticeEvening(naive("2026-09-12T20:30:00"))).toBe("2026-09-12")
    expect(noticeEvening(naive("2026-09-12T22:29:00"))).toBe("2026-09-12")
    expect(noticeEvening(naive("2026-09-12T22:30:00"))).toBeUndefined()
    expect(noticeEvening(naive("2026-09-13T00:10:00"))).toBeUndefined()
  })
})

describe("who hears, by the day of the works", () => {
  test("Sunday's works are told on Saturday evening, and only to those who travel Sunday to Thursday", () => {
    const sunday = [works("2026-09-13T04:30:00", "2026-09-14T04:00:00")]
    expect(evenings(sunday, null)).toEqual(["SAT"])
    expect(evenings(sunday, SUN_THU)).toEqual(["SAT"])
    expect(evenings(sunday, FRI_SAT)).toEqual([])
    // From just after midnight it is still Sunday's news, not Saturday's.
    expect(evenings([works("2026-09-13T00:01:00", "2026-09-14T04:00:00")], FRI_SAT)).toEqual([])
  })

  test("weekend works do not reach those who travel Sunday to Thursday, though they end on Sunday at 04:00", () => {
    const weekend = [works("2026-09-11T00:01:00", "2026-09-13T04:00:00")]
    expect(evenings(weekend, FRI_SAT)).toEqual(["THU"])
    expect(evenings(weekend, null)).toEqual(["THU"])
    expect(evenings(weekend, SUN_THU)).toEqual([])
  })

  test("works over several days are told once, before the first day that counts", () => {
    const long = [works("2026-09-10T22:00:00", "2026-09-16T04:00:00")]
    expect(evenings(long, null)).toEqual(["WED"])
    expect(evenings(long, SUN_THU)).toEqual(["WED"])
    expect(evenings(long, FRI_SAT)).toEqual(["THU"])
    // Begun on Friday, they reach a Sunday-to-Thursday traveller on Sunday.
    expect(evenings([works("2026-09-11T14:00:00", "2026-09-16T04:00:00")], SUN_THU)).toEqual(["SAT"])
  })

  test("each weekend of recurring works is told of", () => {
    const recurring = works("", "", {
      windows: [
        { from: "2026-09-04T00:01:00", to: "2026-09-06T04:00:00" },
        { from: "2026-09-11T00:01:00", to: "2026-09-13T04:00:00" },
      ],
    })
    expect(notice([recurring], naive("2026-09-03T20:30:00"), FRI_SAT)?.window.from).toBe("2026-09-04T00:01:00")
    expect(notice([recurring], THU, FRI_SAT)?.window.from).toBe("2026-09-11T00:01:00")
  })

  test("night works reach a station with night trains, and not one without", () => {
    const night = [works("2026-09-14T00:01:00", "2026-09-14T04:00:00")]
    expect(notice(night, SUN, SUN_THU)?.headline.lineId).toBe("1")
    expect(notice(night, SUN, FRI_SAT)).toBeUndefined()
    // Only line 2 was asked for, and it does not run at night.
    expect(notice(night, SUN, SUN_THU, ["2"])).toBeUndefined()
  })
})

describe("what the notice is about", () => {
  const sunday = works("2026-09-13T04:30:00", "2026-09-14T04:00:00")

  test("only works on the lines asked for, wherever on them", () => {
    expect(notice([sunday], SAT, null, null, LOD)?.headline.section.fromStationId).toBe(HERZLIYA)
    expect(notice([sunday], SAT, null, null, RISHON)).toBeUndefined()
    expect(notice([{ ...sunday, lineIds: ["2"] }], SAT, null, ["1"])).toBeUndefined()
    expect(notice([{ ...sunday, lineIds: ["2"] }], SAT, null, ["2"])?.headline.lineId).toBe("2")
  })

  test("the worst of several", () => {
    const closed = { ...sunday, id: "announcement:closed", kind: "skippedStops" as const, stationIds: [SAVIDOR] }
    const both = notice([closed, sunday], SAT)
    expect(both?.headline.id).toBe("announcement:abc")
    expect(both?.level).toBe("partSuspended")
  })
})

test("which days a period has in it", () => {
  const friday = { from: "2026-09-11T00:01:00", to: "2026-09-12T04:00:00" }
  expect(touchesDays(friday, SUN_THU)).toBe(false)
  expect(touchesDays(friday, FRI_SAT)).toBe(true)
  expect(touchesDays({ ...friday, to: null }, SUN_THU)).toBe(true)
})

describe("the notice's words", () => {
  const body = (from: string, to: string | null, now: number, locale: "he" | "en" | "ru" | "ar" = "en") =>
    upcomingMessage(notice([works(from, to)], now)!, locale).body

  test("name the day, in the device's language", () => {
    const sunday = ["2026-09-13T00:01:00", "2026-09-15T04:00:00", SAT] as const
    const stretch = "No service between Herzliya and Tel Aviv - Savidor Center"
    expect(body(...sunday)).toBe(`Planned works on Sunday: ${stretch} – Infrastructure works`)
    expect(body(...sunday, "he")).toStartWith("עבודות מתוכננות ביום ראשון: אין שירות בין הרצליה")
    expect(body(...sunday, "ru")).toStartWith("Плановые работы, воскресенье: ")
    expect(body(...sunday, "ar")).toStartWith("أعمال مخططة يوم الأحد: ")
  })

  test("name the line, and the stations trains pass by", () => {
    const closed = works("2026-09-13T04:30:00", "2026-09-14T04:00:00", { kind: "skippedStops", stationIds: [HERZLIYA, SAVIDOR] })
    const message = upcomingMessage(notice([closed], SAT, null, ["2"], LOD)!, "en")
    expect(message.title).toBe("Binyamina – Ashkelon")
    expect(message.body).toContain("Some trains are not stopping at Herzliya, Tel Aviv - Savidor Center")
  })

  test("give the hours when the works do not take the whole day", () => {
    expect(body("2026-09-13T22:00:00", "2026-09-15T04:00:00", SAT)).toStartWith("Planned works on Sunday (from 22:00): ")
    expect(body("2026-09-13T10:00:00", "2026-09-13T14:00:00", SAT)).toStartWith("Planned works on Sunday (10:00–14:00): ")
    expect(body("2026-09-11T00:01:00", "2026-09-11T12:00:00", THU)).toStartWith("Planned works on Friday (until 12:00): ")
    expect(body("2026-09-13T00:01:00", "2026-09-13T23:59:00", SAT)).toStartWith("Planned works on Sunday: ")
  })

  test("give an hour only where Israel Railways gave it, and Saturday evening its name", () => {
    const saturday = ["2026-09-12T16:00:00", "2026-09-13T04:00:00", FRI] as const
    expect(body(...saturday, "he")).toStartWith("עבודות מתוכננות במוצאי שבת: ")
    expect(body(...saturday)).toStartWith("Planned works on Saturday evening: ")

    const given = (from: string, to: string, times: { fromTimeGiven: boolean; toTimeGiven: boolean }, now: number) =>
      upcomingMessage(notice([works("", "", { windows: [{ from, to, ...times }] })], now)!, "he").body
    const [neither, start, end, both] = [
      { fromTimeGiven: false, toTimeGiven: false },
      { fromTimeGiven: true, toTimeGiven: false },
      { fromTimeGiven: false, toTimeGiven: true },
      { fromTimeGiven: true, toTimeGiven: true },
    ]
    // Late, early and overnight ones too
    expect(given("2026-09-13T22:00:00", "2026-09-13T23:30:00", both, SAT)).toStartWith(
      "עבודות מתוכננות ביום ראשון (22:00–23:30): ",
    )
    expect(given("2026-09-13T04:30:00", "2026-09-13T12:00:00", both, SAT)).toStartWith(
      "עבודות מתוכננות ביום ראשון (04:30–12:00): ",
    )
    expect(given("2026-09-13T22:00:00", "2026-09-14T04:00:00", both, SAT)).toStartWith(
      "עבודות מתוכננות ביום ראשון (22:00–04:00): ",
    )
    expect(given("2026-09-12T16:00:00", "2026-09-13T04:00:00", end, FRI)).toStartWith("עבודות מתוכננות במוצאי שבת (עד 04:00): ")
    // Of the whole day, that would read as its morning
    expect(given("2026-09-13T04:30:00", "2026-09-14T04:00:00", end, SAT)).toStartWith("עבודות מתוכננות ביום ראשון: ")
    expect(given("2026-09-12T16:00:00", "2026-09-13T04:00:00", neither, FRI)).toStartWith("עבודות מתוכננות במוצאי שבת: ")
    expect(given("2026-09-12T21:00:00", "2026-09-13T04:00:00", start, FRI)).toStartWith("עבודות מתוכננות במוצאי שבת (מ־21:00): ")
    expect(given("2026-09-13T22:00:00", "2026-09-15T04:00:00", start, SAT)).toStartWith("עבודות מתוכננות ביום ראשון (מ־22:00): ")
    expect(given("2026-09-13T22:00:00", "2026-09-15T04:00:00", neither, SAT)).toStartWith("עבודות מתוכננות ביום ראשון: ")
  })
})
