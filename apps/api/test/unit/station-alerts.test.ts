import { describe, expect, test } from "bun:test"

import type { TripData } from "../../src/requests/gtfs-route-api"
import type { AnnouncementsState } from "../../src/service-status/state"
import type { AnnouncedUpdate } from "../../src/service-status/updates"
import {
  type AnnouncedMemory,
  type Announcement,
  type Followed,
  announcementsNow,
  canTellNow,
  newPeriod,
  rememberSeen,
  rememberTold,
  stationConcerned,
  updateDuring,
  wasJustTold,
} from "../../src/station-alerts/announced"
import { currentDayType } from "../../src/station-alerts/day-type"
import { announcementMessage, severeMessage } from "../../src/station-alerts/message"
import {
  CALM_MS,
  CONFIRM_MS,
  type SevereMemory,
  decideSevere,
  frequentLines,
  severeDelaysOn as severeDelays,
} from "../../src/station-alerts/severe"
import type { DayType } from "../../src/types/station-alerts"
import { railLineById } from "../../src/status/lines"
import type { AffectedTrain, Disruption, LineStatus, ServiceUpdate } from "../../src/types/service-status"

const train = (trainNumber: number, extra: Partial<AffectedTrain> = {}): AffectedTrain => ({
  trainNumber,
  status: "delayed",
  originStationId: "2800",
  destinationStationId: "5900",
  departureTime: "2026-09-10T09:00:00",
  arrivalTime: "2026-09-10T11:00:00",
  delayMinutes: 0,
  ...extra,
})
const late = (trainNumber: number, delayMinutes: number) => train(trainNumber, { delayMinutes })
const cancelled = (trainNumber: number) => train(trainNumber, { status: "cancelled" })

const disruption = (kind: Disruption["kind"], trains: AffectedTrain[], extra: Partial<Disruption> = {}): Disruption => ({
  id: kind,
  kind,
  level: "severeDelays",
  section: null,
  trains,
  source: "realtime",
  ...extra,
})

const line = (disruptions: Disruption[]): LineStatus => {
  const def = railLineById.get("2")!
  return {
    lineId: "2",
    level: "severeDelays",
    disruptions,
    trains: { active: 8, delayed: 0, cancelled: 0, maxDelayMinutes: 0 },
    line: { badge: def.badge, color: def.color, name: def.name, stationIds: def.stationIds },
  }
}

const severeDelaysOn = (status: LineStatus, isFrequent = true) => severeDelays(status, isFrequent)

describe("severe delays on a line", () => {
  test("take three trains at least 25 minutes late or cancelled", () => {
    expect(severeDelaysOn(line([disruption("delays", [late(1, 59), late(2, 25)])]))).toBeUndefined()
    expect(severeDelaysOn(line([disruption("delays", [late(1, 59), late(2, 25), late(3, 24)])]))).toBeUndefined()
    expect(severeDelaysOn(line([disruption("delays", [late(1, 59), late(2, 25), late(3, 25)])]))).toEqual({
      lineId: "2",
      cancelled: 0,
      maxDelayMinutes: 59,
    })
    expect(
      severeDelaysOn(line([disruption("delays", [late(1, 30)]), disruption("cancellations", [cancelled(2), cancelled(3)])])),
    ).toEqual({ lineId: "2", cancelled: 2, maxDelayMinutes: 30 })
  })

  test("or two on a line with a train an hour, but never one", () => {
    const both = [disruption("cancellations", [cancelled(1)]), disruption("delays", [late(2, 25)])]
    expect(severeDelaysOn(line(both))).toBeUndefined()
    expect(severeDelaysOn(line(both), false)).toEqual({ lineId: "2", cancelled: 1, maxDelayMinutes: 25 })
    expect(severeDelaysOn(line([disruption("delays", [late(1, 90)])]), false)).toBeUndefined()
  })

  test("a line is frequent when it has more than a train an hour one way, around now", () => {
    const now = Date.parse("2026-09-10T09:00:00Z")
    /** Line 2's trains by when they leave, in minutes from now. */
    const isFrequent = (southbound: number[], northbound: number[] = []) => {
      const trip = (minutes: number, stops: number[]) => {
        const ts = now + minutes * 60_000
        return { tripKey: "", trainNumber: 230, stops: stops.map((railId) => ({ railId, arrTs: ts, depTs: ts })) } as TripData
      }
      const trips = [...southbound.map((m) => trip(m, [2800, 3500, 5900])), ...northbound.map((m) => trip(m, [5900, 3500, 2800]))]
      return frequentLines(trips, now).has("2")
    }
    expect(isFrequent([-30, 30], [-15, 45])).toBe(false)
    expect(isFrequent([-30, 0, 30])).toBe(true)
    expect(isFrequent([-90, -30, 30, 90])).toBe(false)
  })

  test("leave out trains cancelled on part of their route, unless badly late", () => {
    const partly = (trains: AffectedTrain[]) => line([disruption("skippedStops", trains, { partlyCancelled: true })])
    const cut = (n: number, delayMinutes = 0) => train(n, { status: "curtailed", delayMinutes })
    expect(severeDelaysOn(partly([cut(1), cut(2), cut(3), cancelled(4)]))).toBeUndefined()
    expect(severeDelaysOn(partly([cut(1, 30), cut(2, 30), cut(3, 30)]))?.maxDelayMinutes).toBe(30)
  })

  test("leave out trains announced works cancel", () => {
    const trains = [cancelled(1), cancelled(2), cancelled(3)]
    expect(severeDelaysOn(line([disruption("suspension", trains, { source: "announcement" })]))).toBeUndefined()
  })
})

describe("whether to push severe delays", () => {
  /** A check a minute, or at the given minutes; the news is taken as sent. */
  const walk = (checks: [minute: number, lineIds: string[]][]) => {
    let memory: SevereMemory = {}
    const told: string[] = []
    for (const [minute, lineIds] of checks) {
      const nowMs = minute * 60_000
      const decision = decideSevere(memory, lineIds, nowMs)
      memory = decision.memory
      for (const id of decision.news) memory[id] = { toldAt: nowMs, lastAt: nowMs }
      if (decision.news.length > 0) told.push(`${decision.news.join(",")}@${minute}`)
    }
    return told
  }
  const calm = CALM_MS / 60_000

  test("once they have lasted a cycle, and not again while they do", () => {
    expect(CONFIRM_MS).toBe(60_000)
    expect(walk(Array.from({ length: 300 }, (_, i) => [i, ["2"]]))).toEqual(["2@1"])
    expect(
      walk([
        [0, ["2"]],
        [1, []],
        [2, ["2"]],
      ]),
    ).toEqual([])
  })

  test("again only after the line was calm for a while", () => {
    const again = (gap: number) =>
      walk([
        [0, ["2"]],
        [1, ["2"]],
        [2, []],
        [1 + gap, ["2"]],
        [2 + gap, ["2"]],
      ])
    expect(again(calm - 1)).toEqual(["2@1"])
    expect(again(calm + 11)).toEqual(["2@1", `2@${calm + 13}`])
    // Severe until minute 9, which is not written down
    const lasting: [number, string[]][] = Array.from({ length: 10 }, (_, i) => [i, ["2"]])
    expect(walk([...lasting, [calm, []], [calm + 8, ["2"]], [calm + 9, ["2"]]])).toEqual(["2@1"])
  })

  test("another line's are news of their own", () => {
    expect(
      walk([
        [0, ["2", "7"]],
        [1, ["2", "7"]],
        [2, ["2", "7", "1"]],
        [3, ["2", "7", "1"]],
      ]),
    ).toEqual(["2,7@1", "1@3"])
  })
})

const text = (en: string) => ({ he: `${en}-he`, en, ru: `${en}-ru`, ar: `${en}-ar` })

const announced = (extra: Partial<AnnouncedUpdate> = {}): AnnouncedUpdate => ({
  id: "update:1",
  category: "disruption",
  isFault: false,
  title: text("Works"),
  summary: text("No trains."),
  details: [],
  lineIds: [],
  closedStationIds: [],
  windows: [{ from: "2026-09-13T00:00:00", to: "2026-09-14T04:00:00" }],
  sourceIds: ["u1"],
  ...extra,
})

/** The one announcement, as the watcher sees it. */
const announcement = (u: AnnouncedUpdate, status: ServiceUpdate["status"] = "upcoming", tags: string[] = []): Announcement => {
  const { windows, isFault: _f, sourceIds: _s, ...shown } = u
  const update: ServiceUpdate = { ...shown, status, prominent: false, closures: [], validity: windows[0] }
  return announcementsNow([update], { updates: [{ ...u, taggedStationIds: tags }] } as unknown as AnnouncementsState)![0]
}

describe("whom an announcement concerns", () => {
  const followed = [
    { stationId: "3100", lineIds: ["1", "2", "7"] },
    { stationId: "3600", lineIds: ["2"] },
  ]
  const NOW = Date.parse("2026-09-10T09:00:00Z")
  const whom = (a: Announcement, to: typeof followed | (Followed & { dayTypes: DayType[] })[], now = NOW) =>
    stationConcerned(a, a.windows[0], to, now)
  const concerns = (u: Partial<AnnouncedUpdate>, tags?: string[]) => whom(announcement(announced(u), "upcoming", tags), followed)

  test("the followers of its lines and stations", () => {
    expect(concerns({ lineIds: ["7"] })).toBe("3100")
    expect(concerns({ lineIds: ["6"] })).toBeUndefined()
    expect(concerns({ lineIds: ["6"], closedStationIds: ["3600"] })).toBe("3600")
    expect(concerns({ category: "station" }, ["680"])).toBeUndefined()
    expect(concerns({ category: "station" }, ["3600"])).toBe("3600")
  })

  test("everyone, when it names neither", () => {
    expect(concerns({})).toBe("3100")
    expect(concerns({ category: "station" })).toBeUndefined()
  })

  test("not those who do not travel on its days", () => {
    const friday = announcement(announced({ windows: [{ from: "2026-09-11T00:01:00", to: "2026-09-12T04:00:00" }] }))
    expect(whom(friday, [{ ...followed[0], dayTypes: ["weekday", "night"] }])).toBeUndefined()
    expect(whom(friday, [{ ...followed[0], dayTypes: ["weekend"] }])).toBe("3100")
  })

  test("a fault in Friday's small hours is Thursday night's", () => {
    const fault = announcement(
      announced({ isFault: true, windows: [{ from: "2026-09-11T01:00:00", to: "2026-09-11T03:00:00" }] }),
      "current",
    )
    const at = Date.parse("2026-09-11T01:30:00Z")
    expect(whom(fault, [{ ...followed[0], dayTypes: ["night"] }], at)).toBe("3100")
    expect(whom(fault, [{ ...followed[0], dayTypes: ["weekday"] }], at)).toBeUndefined()
  })
})

describe("an announcement the device knows", () => {
  const NOW = Date.parse("2026-09-10T09:00:00Z")
  const told = rememberTold({}, announcement(announced()), 0)
  const news = (memory: AnnouncedMemory, u: Partial<AnnouncedUpdate>) =>
    newPeriod(memory, announcement(announced(u)), NOW)?.from?.slice(0, 10)
  const on = (...days: string[]) => ({ windows: days.map((day) => ({ from: `${day}T00:00:00`, to: `${day}T23:00:00` })) })

  test("stays known when reworded or read differently", () => {
    expect(news(told, { id: "update:2", category: "service", title: text("Changes") })).toBeUndefined()
    expect(news(told, { windows: [{ from: "2026-09-13T04:30:00", to: null }] })).toBeUndefined()
    expect(news(told, { sourceIds: ["u1", "popup-9"] })).toBeUndefined()
    expect(news(told, { sourceIds: ["u2"] })).toBe("2026-09-13")
  })

  test("is news again for the dates it gains, but not for the ones it loses or that are over", () => {
    expect(news(told, on("2026-10-04"))).toBe("2026-10-04")
    expect(news(told, on("2026-09-13", "2026-09-20"))).toBe("2026-09-20")
    expect(news(told, on("2026-09-06", "2026-09-13"))).toBeUndefined()
    const both = rememberTold({}, announcement(announced(on("2026-09-13", "2026-09-20"))), 0)
    expect(news(both, on("2026-09-20"))).toBeUndefined()
  })

  test("a pop-up is known by itself, whatever its times", () => {
    const memory = rememberTold({}, announcement(announced({ sourceIds: ["popup-7"] })), 0)
    expect(news(memory, { sourceIds: ["popup-7"], ...on("2026-10-04") })).toBeUndefined()
    expect(news(memory, { sourceIds: ["popup-8"] })).toBe("2026-09-13")
  })

  test("is known even when the model does not say where it read it", () => {
    const unsourced = announcement(announced({ sourceIds: [] }))
    expect(newPeriod(rememberTold({}, unsourced, 0), unsourced, NOW)).toBeUndefined()
  })

  test("makes the evening's reminder too much for a day, if it was told of", () => {
    const hour = 3_600_000
    expect(wasJustTold(told, ["u1"], 23 * hour)).toBe(true)
    expect(wasJustTold(told, ["u1"], 25 * hour)).toBe(false)
    expect(wasJustTold(told, ["u"], hour)).toBe(false)
    expect(wasJustTold(rememberSeen({}, [announcement(announced())], [], 0), ["u1"], hour)).toBe(false)
  })
})

test("only a fault or a pop-up in force is told of at night", () => {
  const night = Date.parse("2026-09-10T03:00:00Z")
  const day = Date.parse("2026-09-10T08:00:00Z")
  const begun = { from: "2026-09-10T02:00:00", to: null }
  const tomorrow = { from: "2026-09-11T00:00:00", to: null }
  const works = announcement(announced())
  const popup = announcement(announced({ sourceIds: ["popup-7"] }))
  expect(canTellNow(works, begun, night)).toBe(false)
  expect(canTellNow(works, begun, day)).toBe(true)
  expect(canTellNow(popup, tomorrow, night)).toBe(false)
  expect(canTellNow(popup, begun, night)).toBe(true)
  expect(canTellNow(announcement(announced({ isFault: true })), begun, night)).toBe(true)
})

describe("the alert's words", () => {
  const on = (lineId: string, cancelledTrains: number, maxDelayMinutes: number) => ({
    lineId,
    cancelled: cancelledTrains,
    maxDelayMinutes,
  })

  test("name each line in severe trouble", () => {
    expect(severeMessage([on("2", 1, 42), on("9", 2, 0)], "en")).toEqual({
      title: "Severe delays",
      body: "Binyamina – Ashkelon: trains up to 42 minutes late, cancelled trains: 1\nLod – Rishon LeTsiyon: cancelled trains: 2",
    })
    expect(severeMessage([on("2", 0, 42)], "he").body).toBe("בנימינה – אשקלון: איחורים של עד 42 דקות")
    expect(severeMessage([on("2", 0, 42)], "ru").body).toStartWith("Биньямина – Ашкелон: ")
    const many = severeMessage(
      ["1", "2", "3", "5", "7"].map((id) => on(id, 0, 30)),
      "en",
    )
    expect(many.body.split("\n")).toHaveLength(4)
    expect(many.body).toEndWith("More lines affected: 2")
  })

  test("give the dates that are news", () => {
    const a = announcement(announced(), "current")
    const period = { from: "2026-09-18T00:00:00", to: "2026-09-19T04:00:00" }
    const update = updateDuring(a, period, Date.parse("2026-09-13T09:00:00Z"))
    expect(announcementMessage(update, "en").body).toBe("Friday, September 18: No trains.")
  })

  test("say when an announced change is, while it has yet to begin", () => {
    const body = (from: string, to: string | null, status: ServiceUpdate["status"] = "upcoming", locale: "he" | "en" = "en") =>
      announcementMessage(announcement(announced({ windows: [{ from, to }] }), status).update, locale).body
    expect(body("2026-09-11T00:00:00", "2026-09-12T04:00:00")).toBe("Friday, September 11: No trains.")
    expect(body("2026-09-11T00:00:00", "2026-09-12T04:00:00", "upcoming", "he")).toBe("יום שישי, 11 בספטמבר: No trains.-he")
    expect(body("2026-09-11T23:00:00", "2026-09-12T04:00:00")).toStartWith("Friday, September 11: ")
    expect(body("2026-09-11T00:00:00", "2026-09-13T04:00:00")).toMatch(/^September 11\s–\s12: /)
    expect(body("2026-09-11T00:00:00", null)).toBe("From September 11: No trains.")
    expect(body("2026-09-12T16:00:00", "2026-09-13T04:00:00")).toBe("Saturday evening, September 12: No trains.")
    expect(body("2026-09-12T16:00:00", "2026-09-13T04:01:00")).toMatch(/^September 12\s–\s13: /)
    expect(body("2026-09-12T16:00:00", "2026-09-13T04:00:00", "upcoming", "he")).toStartWith("מוצאי שבת, 12 בספטמבר: ")
    expect(body("2026-09-11T00:00:00", null, "current")).toBe("No trains.")
  })
})

describe("the timetable's day", () => {
  test("matches the app's map: nights after Sun–Thu until 04:30, Fri–Sat service days are the weekend", () => {
    expect(currentDayType(Date.parse("2026-09-09T12:00:00Z"))).toBe("weekday") // Wednesday noon
    expect(currentDayType(Date.parse("2026-09-10T01:00:00Z"))).toBe("night") // Thursday 01:00
    expect(currentDayType(Date.parse("2026-09-10T04:30:00Z"))).toBe("weekday") // Thursday 04:30
    expect(currentDayType(Date.parse("2026-09-11T12:00:00Z"))).toBe("weekend") // Friday
    expect(currentDayType(Date.parse("2026-09-13T01:00:00Z"))).toBe("weekend") // Saturday's trains past midnight
    expect(currentDayType(Date.parse("2026-09-13T12:00:00Z"))).toBe("weekday") // Sunday
    expect(currentDayType(Date.parse("2026-09-12T01:00:00Z"))).toBe("weekend") // Saturday 01:00: no night trains after Friday
  })
})
