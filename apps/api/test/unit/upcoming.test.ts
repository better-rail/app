import { describe, expect, test } from "bun:test"

import type { AnnouncedDisruption } from "../../src/service-status/extraction"
import type { StationAlertState } from "../../src/station-alerts/derive"
import { upcomingMessage } from "../../src/station-alerts/message"
import { noticeEvening, rememberNotice, upcomingNotice, upcomingWorks, wasForetold } from "../../src/station-alerts/upcoming"
import type { DayType } from "../../src/types/station-alerts"

// Line 2 (Binyamina – Ashkelon) calls at both; line 1 (Nahariya – Modi'in) too, and at night.
const HERZLIYA = "3500"
const SAVIDOR = "3700"
const LOD = "5000"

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

  test("only the station's works, on the lines asked for", () => {
    expect(notice([sunday], SAT, null, null, LOD)).toBeUndefined()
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

describe("the start of works already told of", () => {
  const sundays = notice([works("2026-09-13T22:00:00", null)], SAT)!
  const told = { upcoming: rememberNotice(undefined, sundays, "2026-09-12", SAT) }
  const state = (extra: Partial<StationAlertState> = {}): StationAlertState => ({
    kind: "planned",
    level: "partSuspended",
    headline: { id: "announcement:abc", lineId: "2", kind: "suspension", source: "announcement", section: null },
    trains: { maxDelayMinutes: 0, cancelled: 0, late: 0, lineIds: [] },
    signature: "planned:announcement:abc",
    ...extra,
  })
  const sunday = naive("2026-09-13T22:01:00")

  test("is not news, unless it is worse, something else, or another time", () => {
    expect(wasForetold(told, state(), sunday)).toBe(true)
    expect(wasForetold(told, state({ level: "suspended" }), sunday)).toBe(false)
    expect(wasForetold(told, state({ kind: "cancellations", headline: undefined }), sunday)).toBe(false)
    expect(wasForetold(told, state(), naive("2026-09-13T21:59:00"))).toBe(false)
    expect(wasForetold(told, state(), naive("2026-09-14T22:00:00"))).toBe(false)
    expect(wasForetold(undefined, state(), sunday)).toBe(false)
  })
})

describe("what is remembered of the notices", () => {
  const nightly = works("", "", {
    windows: [
      { from: "2026-09-13T22:00:00", to: "2026-09-14T04:00:00" },
      { from: "2026-09-14T22:00:00", to: "2026-09-15T04:00:00" },
    ],
  })
  const begun = { kind: "planned", level: "partSuspended", headline: { id: nightly.id } } as StationAlertState
  const tonight = naive("2026-09-13T22:01:00")
  const tomorrow = naive("2026-09-14T22:01:00")

  test("a notice about tomorrow's window does not cover the one that begins tonight", () => {
    // Subscribed on Sunday: never told of that night's works.
    const upcoming = rememberNotice(undefined, notice([nightly], SUN)!, "2026-09-13", SUN)
    expect(wasForetold({ upcoming }, begun, tonight)).toBe(false)
    expect(wasForetold({ upcoming }, begun, tomorrow)).toBe(true)
  })

  test("nor does it forget that tonight's was told of", () => {
    const first = rememberNotice(undefined, notice([nightly], SAT)!, "2026-09-12", SAT)
    const upcoming = rememberNotice({ upcoming: first }, notice([nightly], SUN)!, "2026-09-13", SUN)
    expect(wasForetold({ upcoming }, begun, tonight)).toBe(true)
    expect(wasForetold({ upcoming }, begun, tomorrow)).toBe(true)
  })

  test("works the notice did not mention are still news when they begin", () => {
    const closed = { ...nightly, id: "announcement:closed", kind: "skippedStops" as const, stationIds: [SAVIDOR] }
    const upcoming = rememberNotice(undefined, notice([closed, nightly], SAT)!, "2026-09-12", SAT)
    const other = { ...begun, level: "minorDelays", headline: { id: closed.id } } as StationAlertState
    expect(wasForetold({ upcoming }, begun, tonight)).toBe(true)
    expect(wasForetold({ upcoming }, other, tonight)).toBe(false)
  })

  test("works that are over are dropped", () => {
    const first = rememberNotice(undefined, notice([nightly], SAT)!, "2026-09-12", SAT)
    const monday = naive("2026-09-14T20:30:00")
    const next = notice([works("2026-09-15T10:00:00", null, { id: "announcement:next" })], monday)!
    expect(rememberNotice({ upcoming: first }, next, "2026-09-14", monday).works.map((w) => w.id)).toEqual(["announcement:next"])
  })
})

describe("the notice's words", () => {
  const body = (from: string, to: string | null, now: number, locale: "he" | "en" | "ru" | "ar" = "en", lines?: string[]) =>
    upcomingMessage(notice([works(from, to)], now, null, lines ?? null)!, SAVIDOR, locale, lines !== undefined).body

  test("name the day, in the device's language", () => {
    const sunday = ["2026-09-13T00:01:00", "2026-09-15T04:00:00", SAT] as const
    const stretch = "No service between Herzliya and Tel Aviv - Savidor Center"
    expect(body(...sunday)).toBe(`Planned works on Sunday: ${stretch} – Infrastructure works`)
    expect(body(...sunday, "he")).toStartWith("עבודות מתוכננות ביום ראשון: אין שירות בין הרצליה")
    expect(body(...sunday, "ru")).toStartWith("Плановые работы, воскресенье: ")
    expect(body(...sunday, "ar")).toStartWith("أعمال مخططة يوم الأحد: ")
    expect(body(...sunday, "en", ["2"])).toStartWith("Binyamina – Ashkelon: Planned works on Sunday: ")
  })

  test("give the hours when the works do not take the whole day", () => {
    expect(body("2026-09-13T22:00:00", "2026-09-15T04:00:00", SAT)).toStartWith("Planned works on Sunday (from 22:00): ")
    expect(body("2026-09-13T10:00:00", "2026-09-13T14:00:00", SAT)).toStartWith("Planned works on Sunday (10:00–14:00): ")
    expect(body("2026-09-11T00:01:00", "2026-09-11T12:00:00", THU)).toStartWith("Planned works on Friday (until 12:00): ")
    expect(body("2026-09-13T00:01:00", "2026-09-13T23:59:00", SAT)).toStartWith("Planned works on Sunday: ")
  })
})
