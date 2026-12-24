import { describe, expect, test } from "bun:test"

import type { TripData } from "../../src/requests/gtfs-route-api"
import { MAX_GAP_MS, linePeriodChanges, trainRecords } from "../../src/service-status/history"
import type { TimetableCheck } from "../../src/service-status/timetable"
import type { SiriSnapshot, TrainRealtime } from "../../src/siri/types"
import type { ServiceStatusInput } from "../../src/status/service-status"
import type { LineStatus, ServiceStatusLevel } from "../../src/types/service-status"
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
  window: { from: "", to: "" },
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

describe("trainRecords", () => {
  test("a tracked train has its delays and is known to run", () => {
    const snapshot = siri({ latestDelayMin: 8, stations: { 5900: { delayMin: 6 } } })
    expect(records({ snapshot })).toEqual([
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
      },
    ])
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

  test("the timetable vouches for a train it looked up, but only beside a live feed", () => {
    expect(records({ snapshot: siri(), timetable: check() })[0].cancelled).toBe(false)
    expect(records({ snapshot: siri(), timetable: check({ unchecked: [KEY] }) })[0].cancelled).toBeNull()
    expect(records({ timetable: check() })[0].cancelled).toBeNull()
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

describe("linePeriodChanges", () => {
  const line = (lineId: string, level: ServiceStatusLevel) => ({ lineId, level, disruptions: [] }) as unknown as LineStatus
  const open = [
    { id: 1, line_id: "1", level: "goodService" },
    { id: 2, line_id: "2", level: "goodService" },
  ]
  const now = new Date(NOW_REAL).toISOString()
  const ago = (ms: number) => new Date(NOW_REAL - ms).toISOString()

  test("only the lines whose level changed close and open a period", () => {
    const lines = [line("1", "goodService"), line("2", "severeDelays")]
    expect(linePeriodChanges(open, lines, ago(60_000), NOW_REAL)).toEqual({
      close: [{ id: 2, endedAt: now }],
      open: [lines[1]],
    })
  })

  test("a line gone from the catalogue closes its period", () => {
    expect(linePeriodChanges(open, [line("1", "goodService")], ago(60_000), NOW_REAL)).toEqual({
      close: [{ id: 2, endedAt: now }],
      open: [],
    })
  })

  test("after a gap every period ends at the last record and starts anew", () => {
    const lines = [line("1", "goodService"), line("2", "goodService")]
    expect(linePeriodChanges(open, lines, ago(MAX_GAP_MS), NOW_REAL)).toEqual({ close: [], open: [] })
    const last = ago(MAX_GAP_MS + 1)
    expect(linePeriodChanges(open, lines, last, NOW_REAL)).toEqual({
      close: [
        { id: 1, endedAt: last },
        { id: 2, endedAt: last },
      ],
      open: lines,
    })
  })
})
