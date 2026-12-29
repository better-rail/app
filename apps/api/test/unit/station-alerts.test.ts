import { describe, expect, test } from "bun:test"

import {
  type AlertMemory,
  CLEARED_WINDOW_MS,
  CONFIRM_MS,
  MIN_GAP_MS,
  type StationAlertState,
  decideAlert,
  deriveStationAlertState,
} from "../../src/station-alerts/derive"
import { currentDayType } from "../../src/station-alerts/day-type"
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
    expect(state.signature).toBe("closure:suspension:3500-3700")
  })

  test("a disruption elsewhere on the line is not the station's news", () => {
    const suspended = disruption("suspension:5000-5900", "suspension", "suspended", [LOD, "5200", "5800", "5900"])
    const state = derive(snapshot([line("2", "suspended", [suspended])]), departures({ "2": [train("09:10")] }))
    expect(state.kind).toBe("good")
  })

  test("a skipped stop affects the train, not the whole line", () => {
    const skipping = disruption("skipped:3500", "skippedStops", "severeDelays", [HERZLIYA])
    const snap = snapshot([line("2", "severeDelays", [skipping])])
    const skipped = train("09:10", { cancelled: true, partlyCancelled: true })
    const state = derive(snap, departures({ "2": [skipped] }))
    const { memory } = decideAlert(undefined, state, 0)
    const { push } = decideAlert(memory, state, CONFIRM_MS)
    expect(alertMessage(push!, state, HERZLIYA, "en", false).body).toBe("The 09:10 to Ashkelon won't run from this station")
    // Trains beyond the horizon do not count.
    expect(derive(snap, departures({ "2": [train("11:10", { cancelled: true })] })).kind).toBe("good")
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

const state = (kind: StationAlertState["kind"], level: ServiceStatusLevel, extra: Partial<StationAlertState> = {}) => ({
  kind,
  level,
  signature: kind,
  closedLineIds: [],
  trains: [],
  ...extra,
})

const closure = (id: string, level: ServiceStatusLevel = "suspended"): StationAlertState =>
  state("closure", level, {
    signature: `closure:${id}`,
    headline: { id, lineId: "2", kind: "suspension", source: "realtime", section: null },
    closedLineIds: ["2"],
  })

const delayed = (delayMinutes: number) =>
  derive(snapshot([line("2", "severeDelays")]), departures({ "2": [train("09:30", { delayMinutes })] }))

const GOOD: StationAlertState = state("good", "goodService")
const SEVERE = closure("3500-3700", "severeDelays")
const SUSPENDED = closure("3500-3700")
const NO_SERVICE: StationAlertState = state("noService", "noService")
const UNKNOWN: StationAlertState = state("unknown", "unknown", { trains: null })

/** Walk the decision through a series of (state, time) observations, returning the pushes. */
const walk = (steps: [StationAlertState, number][]) => {
  let memory: AlertMemory | undefined
  const pushes: string[] = []
  for (const [s, at] of steps) {
    const decision = decideAlert(memory, s, at)
    memory = decision.memory
    if (decision.push) pushes.push(`${decision.push.type}@${at}`)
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
      [delayed(8), CONFIRM_MS + 60_000],
      [delayed(8), CONFIRM_MS + 120_000],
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

test("a single late train is announced once after confirmation, without an all-clear", () => {
  const late = delayed(20)
  const { pushes } = walk([
    [late, 0],
    [late, CONFIRM_MS],
    [late, CONFIRM_MS + MIN_GAP_MS],
    [GOOD, CONFIRM_MS + MIN_GAP_MS + 60_000],
    [GOOD, 2 * CONFIRM_MS + MIN_GAP_MS + 60_000],
  ])
  expect(pushes).toEqual([`trains@${CONFIRM_MS}`])
})

test("a cancelled train is only said to run again once the timetable confirms it", () => {
  const at = (extra: Partial<StationDeparture>) =>
    derive(snapshot([line("2", "goodService")]), departures({ "2": [train("09:30", extra)] }))
  const { pushes } = walk([
    [at({ cancelled: true }), 0],
    [at({ cancelled: true }), CONFIRM_MS],
    [at({}), 2 * CONFIRM_MS],
    [at({}), 3 * CONFIRM_MS],
    [at({ confirmed: true }), 4 * CONFIRM_MS],
    [at({ confirmed: true }), 5 * CONFIRM_MS],
  ])
  expect(pushes).toEqual([`trains@${CONFIRM_MS}`, `trains@${5 * CONFIRM_MS}`])
})

describe("a train calling at two followed stations", () => {
  type Stop = Partial<StationDeparture> | null
  /** Walk both stations through a check a minute, the later stop first, returning who told what. */
  const ride = (checks: [first: Stop, second: Stop][]) => {
    const memory: Record<string, AlertMemory> = {}
    const told: string[] = []
    checks.forEach((stops, minute) => {
      const [first, second] = [
        ["first", "09:30"],
        ["second", "09:50"],
      ].map(([name, clock], i) => ({
        name,
        state: derive(snapshot([line("2", "goodService")]), departures({ "2": stops[i] ? [train(clock, stops[i])] : [] })),
      }))
      for (const [here, other] of [
        [second, first],
        [first, second],
      ]) {
        const others = [{ memory: memory[other.name] ?? {}, state: other.state }]
        const decision = decideAlert(memory[here.name], here.state, minute * CONFIRM_MS, others)
        memory[here.name] = decision.memory
        if (decision.push) told.push(`${here.name}@${minute}`)
      }
    })
    return told
  }
  const late = (delayMinutes: number) => ({ delayMinutes })
  const cancelled = { cancelled: true }

  test("is told of once, at the station it reaches first", () => {
    expect(
      ride([
        [late(16), late(16)],
        [late(16), late(16)],
        [late(16), late(16)],
        [null, late(16)],
        [null, late(16)],
      ]),
    ).toEqual(["first@1"])
    expect(
      ride([
        [cancelled, cancelled],
        [cancelled, cancelled],
        [cancelled, cancelled],
      ]),
    ).toEqual(["first@1"])
  })

  test("is told of at the later station when it is only news there", () => {
    expect(
      ride([
        [late(10), late(16)],
        [late(10), late(16)],
        [late(16), late(16)],
        [late(16), late(16)],
      ]),
    ).toEqual(["second@1"])
    expect(
      ride([
        [null, late(16)],
        [null, late(16)],
      ]),
    ).toEqual(["second@1"])
  })

  test("is told of again when it gets much later or is cancelled", () => {
    expect(
      ride([
        [late(16), late(16)],
        [late(16), late(16)],
        [null, late(31)],
        [null, late(31)],
      ]),
    ).toEqual(["first@1", "second@3"])
    expect(
      ride([
        [late(16), late(16)],
        [late(16), late(16)],
        [cancelled, cancelled],
        [cancelled, cancelled],
      ]),
    ).toEqual(["first@1", "first@3"])
  })

  test("is told of at the later station when the first has already said all it will", () => {
    const skipped = { cancelled: true, partlyCancelled: true } as const
    expect(
      ride([
        [skipped, {}],
        [skipped, {}],
        [cancelled, cancelled],
        [cancelled, cancelled],
      ]),
    ).toEqual(["first@1", "second@3"])
  })

  test("is told of at each station whose stop alone was cancelled", () => {
    const skipped = { cancelled: true, partlyCancelled: true } as const
    expect(
      ride([
        [skipped, skipped],
        [skipped, skipped],
      ]),
    ).toEqual(["second@1", "first@1"])
    expect(
      ride([
        [skipped, {}],
        [skipped, {}],
        [skipped, { confirmed: true }],
        [skipped, { confirmed: true }],
      ]),
    ).toEqual(["first@1"])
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
