import { describe, expect, test } from "bun:test"

import {
  type AlertMemory,
  type AlertTrain,
  CLEARED_WINDOW_MS,
  CONFIRM_MS,
  MIN_GAP_MS,
  type StationAlertState,
  type TrainsPush,
  decideAlert,
  deriveStationAlertState,
  standingMemory,
} from "../../src/station-alerts/derive"
import { currentDayType } from "../../src/station-alerts/day-type"
import { groupAlerts } from "../../src/station-alerts/history"
import { alertMessage } from "../../src/station-alerts/message"
import { railLineById } from "../../src/status/lines"
import type { Disruption, LineStatus, ServiceStatusLevel, ServiceStatusSnapshot } from "../../src/types/service-status"
import type { StationDeparture, StationDepartures } from "../../src/types/station-departures"

// Line 2 (Binyamina – Ashkelon) calls at Herzliya (3500), Savidor (3700), HaHagana (4900), Lod (5000)…
// Line 1 (Nahariya – Modi'in) also calls at Herzliya and Savidor.
const HERZLIYA = "3500"
const SAVIDOR = "3700"
const LOD = "5000"

const line = (lineId: string, level: ServiceStatusLevel, disruptions: Disruption[] = []): LineStatus => {
  const def = railLineById.get(lineId as never)
  if (!def) throw new Error(`no line ${lineId}`)
  return {
    lineId,
    level,
    disruptions,
    trains: { active: 4, delayed: 0, cancelled: 0, maxDelayMinutes: 0 },
    line: { badge: def.badge, color: def.color, name: def.name, stationIds: def.stationIds },
  }
}

const disruption = (
  id: string,
  kind: Disruption["kind"],
  level: ServiceStatusLevel,
  stationIds: string[],
  extra: Partial<Disruption> = {},
): Disruption => ({
  id,
  kind,
  level,
  section: stationIds.length
    ? { fromStationId: stationIds[0], toStationId: stationIds[stationIds.length - 1], stationIds }
    : null,
  trains: [],
  source: "realtime",
  ...extra,
})

const snapshot = (lines: LineStatus[]): ServiceStatusSnapshot => ({
  schemaVersion: 1,
  generatedAt: "2026-09-10T06:00:00.000Z",
  serviceDate: "2026-09-10",
  realtime: { available: true, updatedAt: "2026-09-10T06:00:00.000Z" },
  announcements: { updatedAt: null },
  timetable: { checkedAt: null, available: false },
  network: {
    level: "goodService",
    counts: { goodService: 1, minorDelays: 0, severeDelays: 0, partSuspended: 0, suspended: 0, noService: 0, unknown: 0 },
  },
  lines,
})

const NOW = Date.parse("2026-09-10T09:00:00Z") // naive: 09:00 Israel time

const train = (clock: string, extra: Partial<StationDeparture> = {}): StationDeparture => ({
  trainNumber: 230,
  time: `2026-09-10T${clock}:00`,
  delayMinutes: 0,
  platform: 1,
  destinationStationId: "5900",
  cancelled: false,
  live: true,
  ...extra,
})

const departures = (byLine: Record<string, StationDeparture[]>, available = true): StationDepartures => ({
  schemaVersion: 1,
  stationId: HERZLIYA,
  generatedAt: "2026-09-10T06:00:00.000Z",
  realtime: { available },
  lines: Object.entries(byLine).map(([lineId, trains]) => ({ lineId, directions: [{ towardsStationId: "5900", trains }] })),
})

const derive = (
  snap: ServiceStatusSnapshot,
  deps: StationDepartures | null,
  lineIds: string[] | null = null,
  stationId = HERZLIYA,
) => deriveStationAlertState({ snapshot: snap, departures: deps, stationId, lineIds, nowNaiveMs: NOW })

describe("a station's alert state", () => {
  test("good service when its lines run and its own trains are fine", () => {
    const state = derive(snapshot([line("1", "goodService"), line("2", "goodService")]), departures({ "2": [train("09:10")] }))
    expect(state.kind).toBe("good")
    expect(state.signature).toBe("good")
  })

  test("no service when no line through it has trains", () => {
    expect(derive(snapshot([line("1", "noService"), line("2", "noService")]), departures({})).kind).toBe("noService")
    expect(derive(snapshot([line("10", "goodService")]), departures({})).kind).toBe("noService")
  })

  test("unknown without live data", () => {
    expect(derive(snapshot([line("2", "unknown")]), departures({ "2": [train("09:10")] }, false)).kind).toBe("unknown")
  })

  test("a suspension naming the station is the story, even when the line is fine elsewhere", () => {
    const suspended = disruption("suspension:3500-3700", "suspension", "suspended", [HERZLIYA, SAVIDOR])
    const state = derive(snapshot([line("2", "suspended", [suspended]), line("1", "goodService")]), departures({}))
    expect(state.kind).toBe("closure")
    expect(state.level).toBe("suspended")
    expect(state.headline?.lineId).toBe("2")
    expect(state.closedLineIds).toEqual(["2"])
    expect(state.signature).toBe("closure:suspension:3500-3700")
  })

  test("a disruption elsewhere on the line is not the station's news", () => {
    const suspended = disruption("suspension:5000-5900", "suspension", "suspended", [LOD, "5200", "5800", "5900"])
    const state = derive(snapshot([line("2", "suspended", [suspended])]), departures({ "2": [train("09:10")] }))
    expect(state.kind).toBe("good")
  })

  test("single trains make no closure: the station's own next trains tell of them", () => {
    const skipping = disruption("skipped:3500", "skippedStops", "severeDelays", [HERZLIYA])
    const cancelled = disruption("cancelled:3500-3700", "cancellations", "severeDelays", [HERZLIYA, SAVIDOR])
    const snap = snapshot([line("2", "severeDelays", [cancelled, skipping])])
    expect(derive(snap, departures({ "2": [train("09:10")] })).kind).toBe("good")

    // A late train is trouble from seven minutes, a badly late or cancelled one severe.
    expect(derive(snap, departures({ "2": [train("09:10", { delayMinutes: 6 })] })).kind).toBe("good")
    const late = derive(snap, departures({ "2": [train("09:10", { delayMinutes: 7 }), train("09:30")] }))
    expect([late.kind, late.level]).toEqual(["trains", "minorDelays"])
    const lost = derive(snap, departures({ "2": [train("09:10", { cancelled: true })] }))
    expect([lost.kind, lost.level]).toEqual(["trains", "severeDelays"])
    expect(lost.trains?.map((t) => [t.time, t.lineId, t.minutesAway])).toEqual([["2026-09-10T09:10:00", "2", 10]])
    // Trains beyond the horizon do not count.
    expect(derive(snap, departures({ "2": [train("11:10", { cancelled: true })] })).kind).toBe("good")
    // Nor do any without live data.
    expect(derive(snap, departures({ "2": [train("09:10", { cancelled: true })] }, false)).trains).toBeNull()
  })

  test("only the lines asked about count", () => {
    const suspended = disruption("suspension:3500-3700", "suspension", "suspended", [HERZLIYA, SAVIDOR])
    const snap = snapshot([line("2", "suspended", [suspended]), line("1", "goodService")])
    const deps = departures({ "1": [train("09:05", { cancelled: true }), train("09:15", { cancelled: true })], "2": [] })
    expect(derive(snap, deps, ["1"]).signature).toBe("trains")
    expect(derive(snap, deps, ["2"]).signature).toBe("closure:suspension:3500-3700")
    expect(derive(snap, deps, ["7"]).kind).toBe("noService")
  })

  test("an announcement naming the station is planned works", () => {
    const works = disruption("announcement:abc", "suspension", "suspended", [HERZLIYA, SAVIDOR], {
      source: "announcement",
      reason: { he: "עבודות", en: "Works", ru: "Работы", ar: "أعمال" },
    })
    const state = derive(snapshot([line("2", "suspended", [works])]), departures({ "2": [train("09:10")] }))
    expect(state.kind).toBe("planned")
    expect(state.headline?.reason?.en).toBe("Works")
  })
})

const alertTrain = (clock: string, extra: Partial<AlertTrain> = {}): AlertTrain => ({
  trainNumber: Number(clock.replace(":", "")),
  time: `2026-09-10T${clock}:00`,
  destinationStationId: "5900",
  delayMinutes: 0,
  cancelled: false,
  lineId: "2",
  minutesAway: 30,
  ...extra,
})

const state = (kind: StationAlertState["kind"], level: ServiceStatusLevel, extra: Partial<StationAlertState> = {}) => ({
  kind,
  level,
  signature: kind,
  closedLineIds: [],
  trains: [],
  ...extra,
})

const closure = (id: string, level: ServiceStatusLevel = "suspended", trains: AlertTrain[] = []): StationAlertState =>
  state("closure", level, {
    signature: `closure:${id}`,
    headline: { id, lineId: "2", kind: "suspension", source: "realtime", section: null },
    closedLineIds: ["2"],
    trains,
  })
const withTrains = (...trains: AlertTrain[]): StationAlertState => state("trains", "severeDelays", { trains })

const GOOD: StationAlertState = state("good", "goodService")
const SEVERE = closure("3500-3700", "severeDelays")
const SUSPENDED = closure("3500-3700")
const NO_SERVICE: StationAlertState = state("noService", "noService")
const UNKNOWN: StationAlertState = state("unknown", "unknown", { trains: null })

/** A push about trains, as what it says of which: "cancelled 1648 / late 1702+20". */
const said = ({ cancelled, running, late, severeDelays }: TrainsPush): string =>
  [
    cancelled.length > 0 && `cancelled ${cancelled.map((t) => t.trainNumber)}`,
    running.length > 0 && `running ${running.map((t) => t.trainNumber)}`,
    severeDelays && `severe +${severeDelays.maxDelayMinutes}`,
    !severeDelays && late.length > 0 && `late ${late.map((t) => `${t.trainNumber}+${t.delayMinutes}`)}`,
  ]
    .filter(Boolean)
    .join(" / ")

/** Walk the decision through a series of (state, time) observations, returning the pushes. */
const walk = (steps: [StationAlertState, number][], start?: AlertMemory) => {
  let memory = start
  const pushes: string[] = []
  for (const [s, at] of steps) {
    const decision = decideAlert(memory, s, at)
    memory = decision.memory
    if (decision.push) pushes.push(`${decision.push.type === "trains" ? said(decision.push) : decision.push.type}@${at}`)
  }
  return { pushes, memory: memory ?? {} }
}

describe("whether to push", () => {
  test("a new disruption is pushed once it has held for a cycle, and not again while it lasts", () => {
    const { pushes } = walk([
      [GOOD, 0],
      [SEVERE, 60_000],
      [SEVERE, 60_000 + CONFIRM_MS],
      [SEVERE, 60_000 + CONFIRM_MS + 60_000],
      [SEVERE, 60_000 + CONFIRM_MS + 600_000],
    ])
    expect(pushes).toEqual([`disruption@${60_000 + CONFIRM_MS}`])
  })

  test("a blip that does not hold is never pushed", () => {
    const { pushes, memory } = walk([
      [SEVERE, 0],
      [GOOD, 30_000],
      [GOOD, 30_000 + CONFIRM_MS],
    ])
    expect(pushes).toEqual([])
    expect(memory.notified).toBeUndefined()
  })

  test("getting worse is pushed again right away; getting better is not", () => {
    const { pushes } = walk([
      [SEVERE, 0],
      [SEVERE, CONFIRM_MS],
      [SUSPENDED, CONFIRM_MS + 60_000],
      [SUSPENDED, CONFIRM_MS + 60_000 + CONFIRM_MS],
      [SEVERE, CONFIRM_MS + 60_000 + CONFIRM_MS + 60_000],
      [SEVERE, CONFIRM_MS + 60_000 + CONFIRM_MS + 60_000 + CONFIRM_MS],
    ])
    expect(pushes).toEqual([`disruption@${CONFIRM_MS}`, `disruption@${CONFIRM_MS + 60_000 + CONFIRM_MS}`])
  })

  test("a different story at the same level waits out the gap", () => {
    const t1 = CONFIRM_MS
    const { pushes } = walk([
      [SUSPENDED, 0],
      [SUSPENDED, t1],
      [closure("3500-4900"), t1 + 60_000],
      [closure("3500-4900"), t1 + 60_000 + CONFIRM_MS],
      [closure("3500-4900"), t1 + MIN_GAP_MS],
    ])
    expect(pushes).toEqual([`disruption@${t1}`, `disruption@${t1 + MIN_GAP_MS}`])
  })

  test("an all-clear follows a reported disruption, once, and only soon after", () => {
    const soon = walk([
      [SEVERE, 0],
      [SEVERE, CONFIRM_MS],
      [GOOD, CONFIRM_MS + 60_000],
      [GOOD, CONFIRM_MS + 60_000 + CONFIRM_MS],
      [GOOD, CONFIRM_MS + 60_000 + CONFIRM_MS + 60_000],
    ])
    expect(soon.pushes).toEqual([`disruption@${CONFIRM_MS}`, `cleared@${CONFIRM_MS + 60_000 + CONFIRM_MS}`])
    expect(soon.memory.notified).toBeUndefined()

    const late = walk([
      [SEVERE, 0],
      [SEVERE, CONFIRM_MS],
      [GOOD, CLEARED_WINDOW_MS + CONFIRM_MS + 60_000],
      [GOOD, CLEARED_WINDOW_MS + CONFIRM_MS + 60_000 + CONFIRM_MS],
    ])
    expect(late.pushes).toEqual([`disruption@${CONFIRM_MS}`])
    expect(late.memory.notified).toBeUndefined()
  })

  test("no service and no data leave what was said standing", () => {
    const { pushes, memory } = walk([
      [SUSPENDED, 0],
      [SUSPENDED, CONFIRM_MS],
      [UNKNOWN, CONFIRM_MS + 60_000],
      [NO_SERVICE, CONFIRM_MS + 120_000],
      [SUSPENDED, CONFIRM_MS + 180_000],
      [SUSPENDED, CONFIRM_MS + 180_000 + CONFIRM_MS],
    ])
    expect(pushes).toEqual([`disruption@${CONFIRM_MS}`])
    expect(memory.notified?.signature).toBe(SUSPENDED.signature)
  })

  test("trains still late or cancelled hold off the all-clear", () => {
    const { pushes } = walk([
      [SEVERE, 0],
      [SEVERE, CONFIRM_MS],
      [withTrains(alertTrain("09:30", { delayMinutes: 8 })), CONFIRM_MS + 60_000],
      [withTrains(alertTrain("09:30", { delayMinutes: 8 })), CONFIRM_MS + 120_000],
      [GOOD, CONFIRM_MS + 180_000],
      [GOOD, CONFIRM_MS + 180_000 + CONFIRM_MS],
    ])
    expect(pushes).toEqual([`disruption@${CONFIRM_MS}`, `cleared@${CONFIRM_MS + 180_000 + CONFIRM_MS}`])
  })

  test("good service with nothing reported is quiet", () => {
    expect(
      walk([
        [GOOD, 0],
        [GOOD, CONFIRM_MS],
        [GOOD, 2 * CONFIRM_MS],
      ]).pushes,
    ).toEqual([])
  })
})

/** Every state for a minute. */
const minutes = (...states: StationAlertState[]) => states.map((s, i) => [s, i * CONFIRM_MS] as [StationAlertState, number])
const atMinute = (words: string, minute: number) => `${words}@${minute * CONFIRM_MS}`

describe("the station's own trains", () => {
  const late = (clock: string, delayMinutes: number, extra: Partial<AlertTrain> = {}) =>
    alertTrain(clock, { delayMinutes, ...extra })
  const lost = (clock: string, extra: Partial<AlertTrain> = {}) => alertTrain(clock, { cancelled: true, ...extra })

  test("a cancelled or badly late train is told of once, with no all-clear after", () => {
    expect(
      walk(minutes(withTrains(lost("16:48")), withTrains(lost("16:48")), withTrains(lost("16:48")), GOOD, GOOD)).pushes,
    ).toEqual([atMinute("cancelled 1648", 1)])
    // Nor again as the delay comes and goes, until it is much worse than told
    const delays = [15, 15, 13, 16, 16, 29, 30, 30].map((d) => withTrains(late("16:48", d)))
    expect(walk(minutes(...delays, GOOD, GOOD)).pushes).toEqual([atMinute("late 1648+15", 1), atMinute("late 1648+30", 7)])
  })

  test("a blip, a small delay and a late train about to arrive are not news", () => {
    expect(walk(minutes(withTrains(lost("16:48")), GOOD, GOOD)).pushes).toEqual([])
    expect(walk(minutes(...Array(3).fill(withTrains(late("16:48", 14))))).pushes).toEqual([])
    expect(walk(minutes(...Array(3).fill(withTrains(late("16:48", 15, { minutesAway: 4 }))))).pushes).toEqual([])
  })

  test("another late train waits out the gap, a cancelled one does not and takes it along", () => {
    const first = late("16:48", 20)
    const both = withTrains(first, late("17:02", 15))
    expect(walk(minutes(withTrains(first), withTrains(first), both, both, both, both, both)).pushes).toEqual([
      atMinute("late 1648+20", 1),
      atMinute("late 1702+15", 1 + MIN_GAP_MS / CONFIRM_MS),
    ])
    const andLost = withTrains(first, late("17:02", 15), lost("17:10"))
    expect(walk(minutes(withTrains(first), withTrains(first), andLost, andLost)).pushes).toEqual([
      atMinute("late 1648+20", 1),
      atMinute("cancelled 1710 / late 1702+15", 3),
    ])
  })

  test("a late train that is then cancelled is told of again", () => {
    const states = [late("16:48", 20), late("16:48", 20), lost("16:48"), lost("16:48")].map((t) => withTrains(t))
    expect(walk(minutes(...states)).pushes).toEqual([atMinute("late 1648+20", 1), atMinute("cancelled 1648", 3)])
  })

  test("a train told of as cancelled is taken back only when the timetable has it", () => {
    const gone = [withTrains(lost("16:48")), withTrains(lost("16:48"))]
    // The live feed goes on predicting trains that were cancelled
    const predicted = withTrains(late("16:48", 20))
    expect(walk(minutes(...gone, predicted, predicted)).pushes).toEqual([atMinute("cancelled 1648", 1)])
    const back = state("good", "goodService", { trains: [alertTrain("16:48", { confirmed: true })] })
    expect(walk(minutes(...gone, back, back, back)).pushes).toEqual([atMinute("cancelled 1648", 1), atMinute("running 1648", 3)])
  })

  test("several badly late trains are told of together, one more is no news, and their end is told", () => {
    const two = [late("16:48", 20), late("17:02", 18)]
    const three = [...two, late("17:10", 25)]
    const { pushes, memory } = walk(
      minutes(
        withTrains(...three),
        withTrains(...three),
        ...Array(8).fill(withTrains(...three, late("17:20", 30))),
        withTrains(late("17:20", 8)),
        GOOD,
        GOOD,
      ),
    )
    expect(pushes).toEqual([atMinute("severe +25", 1), atMinute("cleared", 12)])
    expect(memory.severe).toBeUndefined()

    const worse = withTrains(...three, late("17:20", 40))
    expect(walk(minutes(withTrains(...three), withTrains(...three), ...Array(6).fill(worse))).pushes).toEqual([
      atMinute("severe +25", 1),
      atMinute("severe +40", 6),
    ])
  })

  test("the trains of a closed line go with the closure, those of another line do not", () => {
    const closed = closure("3500-3700", "suspended", [lost("16:48"), lost("16:55", { lineId: "1" })])
    const { pushes } = walk(minutes(closed, closed, closed, withTrains(lost("16:48")), withTrains(lost("16:48"))))
    expect(pushes).toEqual([atMinute("disruption", 1), atMinute("cancelled 1655", 2)])
    // Reopened, they need no word of their own beside the all-clear
    const running = state("good", "goodService", { trains: [alertTrain("16:48", { confirmed: true })] })
    expect(walk(minutes(closed, closed, closed, running, running)).pushes.at(-1)).toBe(atMinute("cleared", 4))
  })

  test("what was told of trains as the station's trouble, before they had names, is not cleared", () => {
    const before: AlertMemory = { notified: { signature: "delays:trains", level: "severeDelays", at: 0 } }
    expect(walk(minutes(GOOD, GOOD), before)).toEqual({ pushes: [], memory: {} })
  })

  test("only what was told stands while the station is not watched", () => {
    const { memory } = walk(
      minutes(withTrains(lost("16:48")), withTrains(lost("16:48")), withTrains(lost("16:48"), lost("17:02"))),
    )
    expect(Object.keys(memory.trains!)).toHaveLength(2)
    expect(Object.keys(standingMemory(memory).trains!)).toEqual(["1648@2026-09-10T16:48:00"])
    expect(standingMemory({ trains: { x: { pending: { news: "late", since: 0 } } } })).toEqual({})
  })
})

describe("the alert's words", () => {
  const suspended = disruption("suspension:3500-3700", "suspension", "suspended", [HERZLIYA, SAVIDOR])

  test("names the station and the stretch, in the device's language", () => {
    const s = derive(snapshot([line("2", "suspended", [suspended])]), departures({}))
    expect(alertMessage({ type: "disruption" }, s, HERZLIYA, "en", false)).toEqual({
      title: "Herzliya",
      body: "No service between Herzliya and Tel Aviv - Savidor Center",
    })
    expect(alertMessage({ type: "disruption" }, s, HERZLIYA, "he", false).title).toBe("הרצליה")
    expect(alertMessage({ type: "cleared" }, s, HERZLIYA, "en", false).body).toBe("Good service has resumed")
  })

  test("leads with the line when the device asked about particular lines", () => {
    const s = derive(snapshot([line("2", "suspended", [suspended])]), departures({}), ["2"])
    expect(alertMessage({ type: "disruption" }, s, HERZLIYA, "en", true).body).toBe(
      "Binyamina – Ashkelon: No service between Herzliya and Tel Aviv - Savidor Center",
    )
  })

  test("names the trains by time and destination", () => {
    const words = (push: Partial<TrainsPush>, locale: "en" | "he" = "en", lines = false) =>
      alertMessage({ type: "trains", cancelled: [], running: [], late: [], ...push }, withTrains(), HERZLIYA, locale, lines).body
    const lost = (clock: string, extra: Partial<AlertTrain> = {}) => alertTrain(clock, { cancelled: true, ...extra })

    expect(words({ cancelled: [lost("16:48")], late: [alertTrain("17:02", { delayMinutes: 15 })] }, "en", true)).toBe(
      "The 16:48 to Ashkelon is cancelled\nThe 17:02 to Ashkelon is running 15 minutes late",
    )
    expect(words({ cancelled: [lost("16:48")] }, "he")).toBe("הרכבת של 16:48 לאשקלון בוטלה")
    expect(words({ cancelled: [lost("16:48", { partlyCancelled: true })] })).toBe(
      "The 16:48 to Ashkelon won't run from this station",
    )
    expect(words({ running: [alertTrain("16:48"), alertTrain("17:02", { delayMinutes: 23 })] })).toBe(
      "The 16:48 to Ashkelon is running after all\nThe 17:02 to Ashkelon is running after all, 23 minutes late",
    )
    // Too many to name one by one
    expect(words({ cancelled: ["16:01", "16:02", "16:03", "16:04", "16:05"].map((clock) => lost(clock)) })).toBe(
      "5 of the next trains are cancelled: 16:01 to Ashkelon, 16:02 to Ashkelon, 16:03 to Ashkelon, 16:04 to Ashkelon, …",
    )
    const severeDelays = { maxDelayMinutes: 25, lineIds: ["2"] }
    expect(words({ severeDelays })).toBe("Severe delays – trains are running up to 25 minutes late")
    expect(words({ severeDelays }, "en", true)).toStartWith("Binyamina – Ashkelon: Severe delays")
  })

  test("planned works carry Israel Railways' reason", () => {
    const works = disruption("announcement:abc", "suspension", "suspended", [HERZLIYA, SAVIDOR], {
      source: "announcement",
      reason: { he: "עבודות תשתית", en: "Infrastructure works", ru: "", ar: "" },
    })
    const s = derive(snapshot([line("2", "suspended", [works])]), departures({}))
    expect(alertMessage({ type: "disruption" }, s, HERZLIYA, "ru", false).body).toBe(
      "Плановые работы: Движение между Герцлия и Тель-Авив - Мерказ - Центральная не осуществляется – Infrastructure works",
    )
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

describe("the record of what was sent", () => {
  test("counts the devices each wording went to", () => {
    const alert = {
      stationId: HERZLIYA,
      push: "trains",
      level: "severeDelays" as const,
      subject: "1648",
      provider: "ios" as const,
      locale: "en" as const,
      message: { title: "Herzliya", body: "The 16:48 to Ashkelon is cancelled" },
      delivered: true,
    }
    const rows = groupAlerts([alert, alert, { ...alert, delivered: false }, { ...alert, locale: "he" }])
    expect(rows.map((r) => [r.locale, r.devices, r.failed])).toEqual([
      ["en", 2, 1],
      ["he", 1, 0],
    ])
  })
})
