/**
 * status-history-writes.test.ts — what the service status record costs in rows written, and that sparing
 * the unchanged ones leaves the same record as writing every followed train anew each minute.
 */
import type { D1Database, D1PreparedStatement } from "@cloudflare/workers-types"
import { env } from "cloudflare:test"
import { beforeEach, describe, expect, it } from "vitest"

import { applySchema } from "../../src/db"
import type { TripData } from "../../src/requests/gtfs-route-api"
import { bindRuntime } from "../../src/runtime"
import { createHistoryRecorder } from "../../src/service-status/history"
import type { TimetableCheck, TimetableDetails, TripCheck } from "../../src/service-status/timetable"
import type { StationRealtime, TrainRealtime } from "../../src/siri/types"
import type { ServiceStatusInput } from "../../src/status/service-status"
import { parseOffsetSec, toEpochMs } from "../../src/utils/gtfs-time"

const MINUTE = 60_000
const DATE = "2026-09-10"
const START_REAL = Date.parse("2026-09-10T08:00:00+03:00")
const ts = (clock: string) => toEpochMs(DATE, parseOffsetSec(clock))
const nothing = { announcements: async () => null, timetable: async () => null, details: async () => null }

// --- the tables ------------------------------------------------------------------------

/** Everything on record, by key. Ids are left out: they only tell the order, which `ORDER BY` keeps. */
const TABLES = {
  line_status_history: "id",
  disruption_history: "id",
  status_history_state: "id",
  train_history: "service_date, train_number, extra",
  train_stop_history: "service_date, train_number, extra, rail_id",
  train_car_history: "service_date, train_number, extra, position",
  train_change_history: "id",
}
type Table = keyof typeof TABLES
const tables = Object.keys(TABLES) as Table[]

const rowsOf = async (table: Table) => {
  const { results } = await env.DB.prepare(`SELECT * FROM ${table} ORDER BY ${TABLES[table]}`).all<any>()
  return results.map(({ id: _, ...row }) => row)
}
const record = async () => Object.fromEntries(await Promise.all(tables.map(async (table) => [table, await rowsOf(table)])))
const clear = () => env.DB.batch(tables.map((table) => env.DB.prepare(`DELETE FROM ${table}`)))

/** `refused`: the batch never reached D1. `replyLost`: it was committed, but the recorder hears of a failure. */
type Failure = "refused" | "replyLost"

/**
 * The database, counting what is written to it. `rewriting` takes the conditions out of the recorder's statements, so
 * that every row it sends is written again, as it was before they had any.
 */
const openDatabase = ({ rewriting = false } = {}) => {
  let schemaOnly = false
  const opened = {
    rowsWritten: 0,
    failNext: undefined as Failure | undefined,
    database: {
      prepare: (sql: string) => {
        schemaOnly = sql.startsWith("CREATE ")
        if (!rewriting) return env.DB.prepare(sql)
        const unconditional = sql
          .replace(/(DO UPDATE SET [\s\S]*?)\s+WHERE \w+ IS NOT [\s\S]*$/, "$1")
          .replace(/position NOT IN \(SELECT value FROM json_each\(\?\)\)/, "? IS NOT NULL")
        // A condition left in would make this the same as what it is compared with.
        if (/\bIS NOT \(|\bNOT IN\b/.test(unconditional)) throw new Error(`Still conditional: ${unconditional}`)
        return env.DB.prepare(unconditional)
      },
      batch: async (statements: D1PreparedStatement[]) => {
        // Left alone is the schema, which a new recorder applies first.
        const failure = schemaOnly ? undefined : opened.failNext
        if (!schemaOnly) opened.failNext = undefined
        if (failure === "refused") throw new Error("D1_ERROR: refused")
        const results = await env.DB.batch(statements)
        for (const { meta } of results) opened.rowsWritten += meta.rows_written
        if (failure === "replyLost") throw new Error("D1_ERROR: Network connection lost.")
        return results
      },
    } as unknown as D1Database,
  }
  return opened
}

// --- the trains ------------------------------------------------------------------------

const trip = (trainNumber: number, ...stops: [railId: number, clock: string][]): TripData => ({
  tripKey: `${DATE}#T${trainNumber}`,
  trainNumber,
  stops: stops.map(([railId, clock]) => ({ railId, platform: 1, arrTs: ts(clock), depTs: ts(clock) })),
})
const trips = [
  trip(100, [3700, "08:00"], [4600, "08:05"], [4900, "08:12"], [3500, "08:20"]),
  trip(102, [3700, "08:02"], [4600, "08:07"], [4900, "08:14"], [3500, "08:22"]),
  trip(104, [3500, "08:01"], [4900, "08:09"], [4600, "08:16"], [3700, "08:24"]),
]
const extra = { trainNumber: 9100, serviceDate: DATE, stops: trip(9100, [3700, "08:03"], [3500, "08:18"]).stops }

const cars = (...ids: number[]) => ({
  type: "DD",
  count: ids.length,
  seats: ids.length * 125,
  cars: ids.map((id, i) => ({ id, position: i + 2, type: "DD", model: i ? "NS81" : null, accessible: i === 0, bicycle: false })),
})

type Minute = {
  /** By train number; no live feed at all when left out. */
  live?: Record<number, Partial<TrainRealtime>>
  /** By train number, for the trains that differ from the schedule; no timetable check at all when left out. */
  check?: Record<number, TripCheck>
  /** By `trainKey` without its date. */
  details?: Record<string, Partial<TimetableDetails["trains"][string]>>
  extras?: (typeof extra)[]
}

const statusAt = (minute: number, { live, check, details, extras = [] }: Minute) => {
  const nowRealMs = START_REAL + minute * MINUTE
  const timetable: TimetableCheck | null = check
    ? {
        updatedAt: nowRealMs,
        feedId: "1",
        window: { from: `${DATE}T00:00:00`, to: `${DATE}T23:59:59` },
        requests: 1,
        trusted: 1,
        scheduled: 1,
        confirmed: 1,
        trains: Object.fromEntries(Object.entries(check).map(([number, trip]) => [`${DATE}#T${number}`, trip])),
        unchecked: [],
        extras,
        messages: [],
      }
    : null
  const input: ServiceStatusInput = {
    trips: new Map(trips.map((t) => [t.tripKey, t])),
    snapshot: live
      ? {
          updatedAt: nowRealMs,
          feedId: "1",
          trains: Object.fromEntries(
            Object.entries(live).map(([number, train]) => [
              `${DATE}#${number}`,
              { routeId: "R", latestDelayMin: 0, stations: {}, ...train },
            ]),
          ),
        }
      : null,
    timetable,
    nowNaiveMs: ts("08:00") + minute * MINUTE,
    nowRealMs,
    serviceDate: DATE,
  }
  const listed: TimetableDetails | null = details
    ? {
        updatedAt: nowRealMs,
        trains: Object.fromEntries(
          Object.entries(details).map(([key, train]) => [`${DATE}#${key}`, { platforms: {}, ...train }]),
        ),
        extras,
      }
    : null
  return { input, details: listed }
}

const late = (delayMin: number, stations: Record<number, Partial<StationRealtime>> = {}): Partial<TrainRealtime> => ({
  latestDelayMin: delayMin,
  stations: Object.fromEntries(
    [3700, 4600, 4900, 3500].map((railId) => [railId, { delayMin, platform: 1, ...stations[railId] }]),
  ),
})

/** Half an hour in which everything that is recorded changes, some of it back and forth, and the sources go quiet in turn. */
const story = (minute: number): Minute => {
  const between = (from: number, to: number) => minute >= from && minute <= to
  return {
    // The delays move, one train skips a stop, and the feed is gone for a while.
    live: between(10, 12)
      ? undefined
      : {
          100: late([0, 0, 3, 3, 6, 6, 4][Math.min(minute, 6)]),
          102: late(minute < 9 ? 1 : 2, { 4600: { delayMin: null, status: "cancelled" } }),
          104: late(0),
        },
    // One train is cancelled, put back and cancelled again; another ends early. Then no check answers any more.
    check: between(17, 21)
      ? undefined
      : {
          ...((between(4, 6) || minute >= 14) && { 104: { cancelled: true } }),
          ...(minute >= 15 && { 102: { curtailedTo: 4900 } }),
        },
    details: between(17, 21)
      ? undefined
      : {
          // Made up anew and back again, then not listed.
          ...(minute < 13 && { "100": { cars: between(5, 7) ? cars(34, 99) : cars(34, 151, 212), platforms: { 4900: 2 } } }),
          "102": { cars: cars(41, 42), platforms: { 3500: minute < 8 ? 3 : 4 } },
          "9100#extra": { cars: cars(61), platforms: { 3500: 2 }, delays: { 3700: 1, 3500: minute < 16 ? 2 : 5 } },
        },
    extras: [extra],
  }
}
const MINUTES = Array.from({ length: 36 }, (_, minute) => minute)

// ---------------------------------------------------------------------------------------

describe("the rows the service status history writes", () => {
  beforeEach(async () => {
    bindRuntime(env)
    await applySchema(env.DB)
    await clear()
  })

  /** The record after each minute of `story`. The recorder starts anew before each of the minutes `restarts` picks. */
  const play = async (
    opened: ReturnType<typeof openDatabase>,
    restarts: (minute: number) => boolean,
    failures: Record<number, Failure> = {},
  ) => {
    await clear()
    let recorder = createHistoryRecorder(nothing)
    const records: Awaited<ReturnType<typeof record>>[] = []
    for (const minute of MINUTES) {
      if (restarts(minute)) recorder = createHistoryRecorder(nothing)
      const { input, details } = statusAt(minute, story(minute))
      opened.failNext = failures[minute]
      const written = recorder.write(input, details, opened.database)
      if (failures[minute]) await expect(written).rejects.toThrow("D1_ERROR")
      else await written
      records.push(await record())
    }
    return records
  }
  const everyMinute = () => true
  const once = (minute: number) => minute === 0

  it("are none but the time of the record while nothing changes, even by a new recorder", async () => {
    const opened = openDatabase()
    const write = async (minute: number) => {
      opened.rowsWritten = 0
      const { input, details } = statusAt(minute, {
        live: { 100: late(3), 102: late(0), 104: late(0) },
        check: {},
        details: { "100": { cars: cars(34, 151, 212) }, "102": { cars: cars(41, 42) } },
      })
      return createHistoryRecorder(nothing).write(input, details, opened.database)
    }
    expect(await write(10)).toMatchObject({ trains: 3, stops: 6, cars: 5 })
    expect(opened.rowsWritten).toBeGreaterThan(14)
    // No train gets to another stop in this minute.
    expect(await write(11)).toEqual({
      lines: { opened: 0, closed: 0 },
      disruptions: { opened: 0, closed: 0 },
      trains: 0,
      stops: 0,
      cars: 0,
      changes: 0,
    })
    expect(opened.rowsWritten).toBe(1)
  })

  it("leave the record that writing every train anew each minute does", async () => {
    const rewriting = openDatabase({ rewriting: true })
    const expected = await play(rewriting, everyMinute)
    // The story is worth comparing: everything there is to record is in it.
    const last = expected[expected.length - 1]
    const seen = (table: Table, column: string) => new Set(last[table].map((row) => row[column]))
    expect(seen("train_stop_history", "outcome")).toEqual(new Set(["called", "skipped", "cutOff", "cancelled"]))
    expect(seen("train_change_history", "kind")).toEqual(
      new Set(["cancelled", "added", "skipped", "endsAt", "platform", "delay"]),
    )
    expect(last.train_history.map((t) => [t.train_number, t.extra, t.max_delay_min, t.cancelled])).toEqual([
      [100, 0, 6, 0],
      [102, 0, 2, 0],
      [104, 0, 0, 1],
      [9100, 1, 5, 0],
    ])
    expect(last.train_car_history.map((c) => c.car_id)).toEqual([34, 151, 212, 41, 42, 61])

    const sparing = openDatabase()
    expect(await play(sparing, everyMinute)).toEqual(expected)
    expect(sparing.rowsWritten).toBeLessThan(rewriting.rowsWritten / 3)
    // Nor does it matter when the recorder is started again.
    expect(await play(openDatabase(), once)).toEqual(expected)
    expect(await play(openDatabase(), (minute) => minute === 0 || minute === 16)).toEqual(expected)
  })

  it("make up for a failed batch the minute after, whether or not it was committed", async () => {
    const failures: Record<number, Failure> = { 5: "replyLost", 8: "refused", 14: "replyLost", 15: "refused", 24: "refused" }
    const expected = await play(openDatabase({ rewriting: true }), everyMinute, failures)
    expect(await play(openDatabase(), everyMinute, failures)).toEqual(expected)
    expect(await play(openDatabase(), once, failures)).toEqual(expected)
  })

  it("take back what a batch thought to have failed did write", async () => {
    const opened = openDatabase()
    const recorder = createHistoryRecorder(nothing)
    const madeUpOf = (minute: number, ...ids: number[]) => {
      const { input, details } = statusAt(minute, { check: {}, details: { "100": { cars: cars(...ids) } } })
      return recorder.write(input, details, opened.database)
    }
    await madeUpOf(1, 34, 151, 212)
    opened.failNext = "replyLost"
    await expect(madeUpOf(2, 34, 99)).rejects.toThrow("Network connection lost")
    expect((await rowsOf("train_car_history")).map((c) => c.car_id)).toEqual([34, 99])
    await madeUpOf(3, 34, 151, 212)
    expect((await rowsOf("train_car_history")).map((c) => c.car_id)).toEqual([34, 151, 212])
  })

  it("put back what went missing from the record, or was altered in it", async () => {
    const opened = openDatabase()
    const recorder = createHistoryRecorder(nothing)
    const write = () => {
      const { input, details } = statusAt(10, story(5))
      return recorder.write(input, details, opened.database)
    }
    await write()
    const expected = await record()
    await env.DB.batch([
      env.DB.prepare(`DELETE FROM train_history WHERE train_number = 100`),
      env.DB.prepare(`DELETE FROM train_stop_history WHERE rail_id = 4600`),
      env.DB.prepare(`DELETE FROM train_car_history WHERE position = 2`),
      env.DB.prepare(`UPDATE train_car_history SET car_id = 1, model = NULL`),
      env.DB.prepare(`DELETE FROM train_change_history`),
    ])
    expect(await record()).not.toEqual(expected)
    await write()
    expect(await record()).toEqual(expected)
  })

  it("fill in what becomes known of a train and its stop one by one, and keep it", async () => {
    const opened = openDatabase()
    const recorder = createHistoryRecorder(nothing)
    const train = { max_delay_min: null, arrival_delay_min: null, cancelled: null, car_type: null, cars: null, seats: null }
    const stop = { outcome: null, delay_min: null, platform: null }
    /** What `minute` brings, and nothing more once it is on record. */
    const learn = async (minute: Minute, trainNow: Partial<Record<keyof typeof train, unknown>>, stopNow: object) => {
      const { input, details } = statusAt(4, minute)
      Object.assign(train, trainNow)
      Object.assign(stop, stopNow)
      for (let again = 0; again < 2; again++) {
        const summary = await recorder.write(input, details, opened.database)
        if (again) expect(summary).toMatchObject({ trains: 0, stops: 0, cars: 0 })
        expect((await rowsOf("train_history"))[0]).toMatchObject({ train_number: 100, ...train })
        expect((await rowsOf("train_stop_history"))[0]).toMatchObject({ train_number: 100, rail_id: 3700, ...stop })
      }
    }
    const live = (latestDelayMin: number, stations: TrainRealtime["stations"]) => ({ 100: { latestDelayMin, stations } })
    await learn({}, {}, {})
    await learn({ details: { "100": { platforms: { 3700: 5 } } } }, {}, { platform: 5 })
    await learn({ live: live(1, { 3700: { delayMin: 1 } }) }, { max_delay_min: 1 }, { delay_min: 1 })
    await learn({ live: live(1, { 3500: { delayMin: 2 } }) }, { arrival_delay_min: 2 }, {})
    await learn({ check: {} }, { cancelled: 0 }, { outcome: "called" })
    await learn({ details: { "100": { cars: cars(34, 151) } } }, { car_type: "DD", cars: 2, seats: 250 }, {})
    await learn({}, {}, {})
  })

  it("follow every field of a car, to and from not known", async () => {
    const opened = openDatabase()
    const recorder = createHistoryRecorder(nothing)
    const first = { id: 34, position: 2, type: "DD", model: "NS81", accessible: false, bicycle: false }
    const write = async (car: { [K in keyof typeof first]: (typeof first)[K] | null }) => {
      const { input, details } = statusAt(1, {
        check: {},
        details: { "100": { cars: { ...cars(34), cars: [car as typeof first] } } },
      })
      const { cars: written } = await recorder.write(input, details, opened.database)
      const [row, ...others] = await rowsOf("train_car_history")
      expect(others).toEqual([])
      expect(row).toEqual({
        service_date: DATE,
        train_number: 100,
        extra: 0,
        position: car.position,
        car_id: car.id,
        type: car.type,
        model: car.model,
        accessible: Number(car.accessible),
        bicycle: Number(car.bicycle),
      })
      return written
    }
    expect(await write(first)).toBe(1)
    for (const change of [
      { id: 35 },
      { type: "EMU" },
      { type: null },
      { model: null },
      { accessible: true },
      { bicycle: true },
    ]) {
      expect(await write({ ...first, ...change })).toBe(1)
      expect(await write(first)).toBe(1)
      expect(await write(first)).toBe(0)
    }
  })

  it("count the first of two cars listed at one position, once", async () => {
    const opened = openDatabase()
    const recorder = createHistoryRecorder(nothing)
    const twice = cars(34, 151)
    twice.cars[1].position = twice.cars[0].position
    const { input, details } = statusAt(1, { check: {}, details: { "100": { cars: twice } } })
    expect(await recorder.write(input, details, opened.database)).toMatchObject({ cars: 1 })
    expect(await recorder.write(input, details, opened.database)).toMatchObject({ cars: 0 })
    expect((await rowsOf("train_car_history")).map((c) => c.car_id)).toEqual([34])
  })
})
