import { describe, expect, test } from "bun:test"

import type { TripData } from "../../src/requests/gtfs-route-api"
import { MAX_GAP_MS, periodChanges, sourceOf, stopRecords, trainFacts, trainRecords } from "../../src/service-status/history"
import type { TimetableCheck } from "../../src/service-status/timetable"
import type { SiriSnapshot, TrainRealtime } from "../../src/siri/types"
import type { ServiceStatusInput } from "../../src/status/service-status"
import type { Disruption, DisruptionKind, DisruptionSource } from "../../src/types/service-status"
import { parseOffsetSec, toEpochMs } from "../../src/utils/gtfs-time"

const DATE = "2026-09-10"
const NOW_REAL = Date.parse("2026-09-10T09:00:00+03:00")
const ts = (clock: string) => toEpochMs(DATE, parseOffsetSec(clock))
const KEY = `${DATE}#t230`

// Train 230 (line 2), 08:30 Herzliya → 09:20 Ashkelon.
const trip: TripData = {
  tripKey: KEY,
  trainNumber: 230,
  stops: [
    { railId: 3500, platform: 1, arrTs: ts("08:30"), depTs: ts("08:30") },
    { railId: 5900, platform: 1, arrTs: ts("09:20"), depTs: ts("09:20") },
  ],
}

const siri = (train?: Partial<TrainRealtime>, updatedAt = NOW_REAL): SiriSnapshot => ({
  updatedAt,
  feedId: "1",
  trains: train ? { [`${DATE}#230`]: { routeId: "r", latestDelayMin: 0, stations: {}, ...train } } : {},
})

const check = (over: Partial<TimetableCheck> = {}): TimetableCheck => ({
  updatedAt: NOW_REAL,
  feedId: "1",
  window: { from: `${DATE}T08:30:00`, to: `${DATE}T11:00:00` },
  requests: 1,
  trusted: 1,
  scheduled: 1,
  confirmed: 1,
  trains: {},
  unchecked: [],
  extras: [],
  messages: [],
  ...over,
})

const records = (over: Partial<ServiceStatusInput> = {}, now = "09:00") =>
  trainRecords({
    trips: new Map([[KEY, trip]]),
    snapshot: null,
    nowNaiveMs: ts(now),
    nowRealMs: NOW_REAL,
    serviceDate: DATE,
    ...over,
  })

describe("trainFacts", () => {
  const facts = (
    over: Partial<ServiceStatusInput> = {},
    now = "08:00",
    details: Parameters<typeof trainFacts>[1]["details"] = null,
  ) =>
    trainFacts(
      { trips: new Map([[KEY, trip]]), snapshot: null, nowNaiveMs: ts(now), nowRealMs: NOW_REAL, serviceDate: DATE, ...over },
      { details },
      7_200_000,
    )
  const news = (...args: Parameters<typeof facts>) =>
    facts(...args)
      .filter((f) => f.value !== f.scheduled)
      .map((f) => [f.kind, f.railId, f.value, f.noticeMin])
  const changed = (trains: TimetableCheck["trains"][string]) => ({ timetable: check({ trains: { [KEY]: trains } }) })

  test("tell what differs from the schedule, and how long before the departure concerned", () => {
    expect(news(changed({ cancelled: true }))).toEqual([["cancelled", null, 1, 30]])
    expect(news(changed({ skipped: [5900] }))).toEqual([["skipped", 5900, 1, 80]])
    expect(news(changed({ curtailedTo: 3500 }))).toEqual([["endsAt", null, 3500, 30]])
    expect(news({ snapshot: siri({ latestDelayMin: 7, stations: { 5900: { delayMin: 7 } } }) }, "08:40")).toEqual([
      ["delay", null, 7, -10],
    ])
    const extras = [{ trainNumber: 8230, serviceDate: DATE, stops: trip.stops }]
    expect(news({ timetable: check({ extras }) })).toEqual([["added", null, 1, 30]])
  })

  test("leave out what nobody can tell, trains too far off and stops behind", () => {
    expect(facts()).toEqual([])
    expect(facts({ timetable: check() }, "06:00")).toEqual([])
    const details = { updatedAt: NOW_REAL, trains: { [`${DATE}#230`]: { platforms: { 3500: 3, 5900: 4 } } }, extras: [] }
    expect(news({ timetable: check() }, "08:00", details)).toEqual([
      ["platform", 3500, 3, 30],
      ["platform", 5900, 4, 80],
    ])
    expect(news({ timetable: check() }, "09:00", details)).toEqual([["platform", 5900, 4, 20]])
  })
})

describe("trainRecords", () => {
  test("delays are the live feed's, the rest the timetable's", () => {
    const snapshot = siri({ latestDelayMin: 8, stations: { 5900: { delayMin: 6 } } })
    expect(records({ snapshot, timetable: check() })).toEqual([
      {
        serviceDate: DATE,
        trainNumber: 230,
        extra: false,
        lineId: "2",
        originRailId: 3500,
        destinationRailId: 5900,
        departureTime: `${DATE}T08:30:00`,
        arrivalTime: `${DATE}T09:20:00`,
        delayMin: 8,
        arrivalDelayMin: 6,
        cancelled: false,
        carType: null,
        cars: null,
        seats: null,
      },
    ])
  })

  test("a live delay does not say that the train ran", () => {
    const snapshot = siri({ latestDelayMin: 50, stations: { 5900: { delayMin: 50 } } })
    expect(records({ snapshot })[0]).toMatchObject({ delayMin: 50, cancelled: null })
    expect(records({ snapshot, timetable: check({ unchecked: [KEY] }) })[0].cancelled).toBeNull()
    // Followed for as long as it is late, but no longer among the trains the check looks up.
    const past = check({ window: { from: `${DATE}T09:21:00`, to: `${DATE}T12:00:00` } })
    expect(records({ snapshot, timetable: past }, "09:51")[0].cancelled).toBeNull()
  })

  test("a train is made up of the cars listed for it", () => {
    const cars = { type: "DD", count: 8, seats: 1016, cars: [] }
    const details = { updatedAt: NOW_REAL, trains: { [`${DATE}#230`]: { cars, platforms: {} } }, extras: [] }
    const input = {
      trips: new Map([[KEY, trip]]),
      snapshot: null,
      nowNaiveMs: ts("09:00"),
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
    }
    expect(trainRecords(input, { details })[0]).toMatchObject({ carType: "DD", cars: 8, seats: 1016 })
  })

  test("a train nobody knows about is recorded as unknown, not as on time", () => {
    const unknown = { delayMin: null, arrivalDelayMin: null, cancelled: null }
    expect(records()[0]).toMatchObject(unknown)
    expect(records({ snapshot: siri() })[0]).toMatchObject(unknown)
    // The snapshot's train-level delay is 0 when no station has a prediction.
    expect(records({ snapshot: siri({ stations: { 5900: { delayMin: null, status: "noReport" } } }) })[0]).toMatchObject(unknown)
    // A stale snapshot is no evidence.
    const stale = siri({ latestDelayMin: 8, stations: { 5900: { delayMin: 8 } } }, NOW_REAL - 3_600_000)
    expect(records({ snapshot: stale })[0]).toMatchObject(unknown)
  })

  test("either source can cancel a train, and its delay then means nothing", () => {
    const cancelled = { delayMin: null, arrivalDelayMin: null, cancelled: true }
    const late = { latestDelayMin: 8, stations: { 5900: { delayMin: 8 } } }
    expect(records({ snapshot: siri({ ...late, cancelled: true }) })[0]).toMatchObject(cancelled)
    expect(records({ snapshot: siri(late), timetable: check({ trains: { [KEY]: { cancelled: true } } }) })[0]).toMatchObject(
      cancelled,
    )
  })

  test("the timetable vouches for a train it looked up, live feed or not", () => {
    expect(records({ snapshot: siri(), timetable: check() })[0].cancelled).toBe(false)
    expect(records({ timetable: check() })[0].cancelled).toBe(false)
    expect(records({ timetable: check({ unchecked: [KEY] }) })[0].cancelled).toBeNull()
  })

  test("an extra train is recorded beside a scheduled one of its number, without that one's delays", () => {
    const stops = trip.stops.map((s) => ({ ...s, arrTs: s.arrTs + 1_200_000, depTs: s.depTs + 1_200_000 }))
    const timetable = check({
      trains: { [KEY]: { cancelled: true } },
      extras: [{ trainNumber: 230, serviceDate: DATE, stops }],
    })
    const snapshot = siri({ latestDelayMin: 8, stations: { 5900: { delayMin: 8 } } })
    const [scheduled, extra] = records({ snapshot, timetable })
    expect(scheduled).toMatchObject({ extra: false, cancelled: true })
    expect(extra).toMatchObject({
      trainNumber: 230,
      extra: true,
      lineId: "2",
      departureTime: `${DATE}T08:50:00`,
      delayMin: null,
      arrivalDelayMin: null,
      cancelled: false,
    })
    // Not before it leaves.
    expect(records({ snapshot, timetable }, "08:49").map((r) => r.extra)).toEqual([false])
  })

  test("a train is followed from its departure until shortly after its expected arrival", () => {
    expect(records({}, "08:29")).toHaveLength(0)
    expect(records({}, "08:30")).toHaveLength(1)
    expect(records({}, "09:35")).toHaveLength(1)
    expect(records({}, "09:36")).toHaveLength(0)
    expect(records({ snapshot: siri({ latestDelayMin: 20, stations: { 5900: { delayMin: 20 } } }) }, "09:50")).toHaveLength(1)
  })
})

describe("stopRecords", () => {
  // Train 230 with two stops on the way: 08:30 Herzliya, 08:40 Savidor, 08:50 HaShalom, 09:20 Ashkelon.
  const long: TripData = {
    ...trip,
    stops: [
      trip.stops[0],
      { railId: 3700, platform: 1, arrTs: ts("08:40"), depTs: ts("08:42") },
      { railId: 4600, platform: 1, arrTs: ts("08:50"), depTs: ts("08:50") },
      trip.stops[1],
    ],
  }
  const stops = (over: Partial<ServiceStatusInput>, now: string) =>
    stopRecords({
      trips: new Map([[KEY, long]]),
      snapshot: null,
      nowNaiveMs: ts(now),
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
      ...over,
    })
  const outcomes = (over: Partial<ServiceStatusInput>, now = "09:20") =>
    stops({ timetable: check(), ...over }, now).map((s) => [s.railId, s.outcome, s.delayMin])

  test("a stop is recorded once the train has left it, delay included", () => {
    const snapshot = siri({
      latestDelayMin: 5,
      stations: { 3500: { delayMin: -1 }, 3700: { delayMin: 5 }, 4600: { delayMin: 6 } },
    })
    expect(outcomes({ snapshot }, "08:46")).toEqual([[3500, "called", 0]])
    expect(outcomes({ snapshot }, "08:47")).toEqual([
      [3500, "called", 0],
      [3700, "called", 5],
    ])
    expect(stops({ snapshot }, "08:47")[1]).toMatchObject({
      stopIndex: 1,
      arrivalTime: `${DATE}T08:40:00`,
      departureTime: `${DATE}T08:42:00`,
    })
  })

  test("skipped, cut-off and cancelled stops are told apart, and have no delay", () => {
    const snapshot = siri({
      liveDestRailId: 4600,
      stations: {
        3500: { delayMin: 2 },
        3700: { delayMin: null, status: "cancelled" },
        4600: { delayMin: 3 },
        5900: { delayMin: 3 },
      },
    })
    expect(outcomes({ snapshot })).toEqual([
      [3500, "called", 2],
      [3700, "skipped", null],
      [4600, "called", 3],
      [5900, "cutOff", null],
    ])
    const cancelled = check({ trains: { [KEY]: { cancelled: true } } })
    expect(outcomes({ snapshot, timetable: cancelled }).map((s) => s[1])).toEqual(Array(4).fill("cancelled"))
  })

  test("without a timetable check only the delay is known", () => {
    const snapshot = siri({ stations: { 3500: { delayMin: 2 } } })
    expect(outcomes({ timetable: null, snapshot }, "08:45")).toEqual([
      [3500, null, 2],
      [3700, null, null],
    ])
    expect(outcomes({ timetable: null }, "08:45")).toEqual([
      [3500, null, null],
      [3700, null, null],
    ])
  })

  test("an extra train's stops are all recorded as it leaves", () => {
    const timetable = check({ extras: [{ trainNumber: 9230, serviceDate: DATE, stops: long.stops }] })
    const extra = stops({ trips: new Map(), timetable }, "08:30")
    expect(extra.map((s) => [s.extra, s.outcome, s.delayMin])).toEqual(Array(4).fill([true, "called", null]))
    expect(stops({ trips: new Map(), timetable }, "08:29")).toEqual([])
  })
})

describe("the history's context", () => {
  const input = (over: Partial<ServiceStatusInput>, now: string): ServiceStatusInput => ({
    trips: new Map([[KEY, trip]]),
    snapshot: null,
    timetable: check(),
    nowNaiveMs: ts(now),
    nowRealMs: NOW_REAL,
    serviceDate: DATE,
    ...over,
  })

  test("a platform is the timetable's, else the live feed's", () => {
    const snapshot = siri({ stations: { 3500: { delayMin: 0, platform: 2 }, 5900: { delayMin: 0, platform: 4 } } })
    const details = { updatedAt: NOW_REAL, trains: { [`${DATE}#230`]: { platforms: { 3500: 3 } } }, extras: [] }
    expect(stopRecords(input({ snapshot }, "09:20"), { details }).map((s) => [s.platform, s.scheduledPlatform])).toEqual([
      [3, 1],
      [4, 1],
    ])
    const timetable = check({ trains: { [KEY]: { cancelled: true } } })
    expect(stopRecords(input({ snapshot, timetable }, "09:20"), { details }).map((s) => s.platform)).toEqual([null, null])
  })

  test("a train on record as cancelled stays so until the timetable has it again", () => {
    const cancelled = new Set([`${DATE}#230`])
    const outcomes = (timetable: TimetableCheck | null) =>
      stopRecords(input({ timetable }, "09:20"), { cancelled }).map((s) => s.outcome)
    expect(outcomes(null)).toEqual(["cancelled", "cancelled"])
    expect(outcomes(check())).toEqual(["called", "called"])
  })

  test("an extra train is followed to its end, with the delays the timetable gives", () => {
    const extras = [{ trainNumber: 9230, serviceDate: DATE, stops: trip.stops }]
    const trains = { [`${DATE}#9230#extra`]: { platforms: { 5900: 4 }, delays: { 3500: 2, 5900: 6 } } }
    // Half an hour in, only the details still list it.
    const context = { details: { updatedAt: NOW_REAL, trains, extras } }
    const extra = (now: string) => input({ trips: new Map() }, now)
    expect(trainRecords(extra("09:10"), context)).toMatchObject([
      { trainNumber: 9230, extra: true, delayMin: 6, arrivalDelayMin: 6 },
    ])
    const stops = (now: string) => stopRecords(extra(now), context).map((s) => [s.railId, s.outcome, s.delayMin, s.platform])
    expect(stops("09:25")).toEqual([
      [3500, "called", 2, null],
      [5900, "called", null, 4],
    ])
    expect(stops("09:26")[1]).toEqual([5900, "called", 6, 4])
    // Details of another check are not trusted for what is extra.
    expect(trainRecords(extra("09:10"), { details: { ...context.details, updatedAt: 0 } })).toEqual([])
  })
})

describe("sourceOf", () => {
  const input = (snapshot: SiriSnapshot | null) => ({ snapshot, nowRealMs: NOW_REAL }) as ServiceStatusInput
  const disruption = (kind: DisruptionKind, source: DisruptionSource = "realtime") =>
    ({ kind, source, trains: [{ trainNumber: 230, departureTime: `${DATE}T08:30:00` }] }) as Disruption

  test("what the live feed does not have came from the timetable", () => {
    const delayed = input(siri({ latestDelayMin: 2, stations: { 5900: { delayMin: 2 } } }))
    for (const kind of ["cancellations", "suspension", "curtailment", "skippedStops"] as const) {
      expect(sourceOf(disruption(kind), delayed)).toBe("timetable")
      expect(sourceOf(disruption(kind), input(null))).toBe("timetable")
    }
    expect(sourceOf(disruption("delays"), delayed)).toBe("realtime")
    expect(sourceOf(disruption("suspension", "announcement"), delayed)).toBe("announcement")
  })

  test("what it does have stays its own", () => {
    expect(sourceOf(disruption("cancellations"), input(siri({ cancelled: true })))).toBe("realtime")
    expect(sourceOf(disruption("curtailment"), input(siri({ liveDestRailId: 3700 })))).toBe("realtime")
    const skipping = siri({ stations: { 3700: { delayMin: null, status: "cancelled" } } })
    expect(sourceOf(disruption("skippedStops"), input(skipping))).toBe("realtime")
  })
})

describe("periodChanges", () => {
  const now = new Date(NOW_REAL).toISOString()
  const ago = (ms: number) => new Date(NOW_REAL - ms).toISOString()
  const keys = { period: (p: { id: number; key: string }) => p.key, current: (key: string) => key }
  const a = { id: 1, key: "a" }
  const b = { id: 2, key: "b" }

  test("what is gone closes, what is new opens once, the rest lasts", () => {
    expect(periodChanges([a, b], ["a", "c", "c"], keys, ago(60_000), NOW_REAL)).toEqual({
      close: [b],
      endedAt: now,
      open: ["c"],
      lasting: [{ period: a, current: "a" }],
    })
  })

  test("after a gap every period ends at the last record and starts anew", () => {
    expect(periodChanges([a, b], ["a", "b"], keys, ago(MAX_GAP_MS), NOW_REAL)).toMatchObject({ close: [], open: [] })
    const last = ago(MAX_GAP_MS + 1)
    expect(periodChanges([a, b], ["a", "b"], keys, last, NOW_REAL)).toEqual({
      close: [a, b],
      endedAt: last,
      open: ["a", "b"],
      lasting: [],
    })
  })
})
