/**
 * status-history.test.ts — the service status record on workerd: the gatherer's own
 * task, and what successive records leave in a local D1.
 */
import { env } from "cloudflare:test"
import { beforeEach, describe, expect, it } from "vitest"

import { getActiveFeed, invalidateActiveFeedCache } from "../../src/db"
import { bindRuntime } from "../../src/runtime"
import { createHistoryRecorder } from "../../src/service-status/history"
import { STATUS_NAME } from "../../src/service-status/state"
import type { TimetableCheck } from "../../src/service-status/timetable"
import type { TrainRealtime } from "../../src/siri/types"
import { type ServiceStatusInput, loadServiceStatusInput } from "../../src/status/service-status"
import { israelServiceClock, makeFeed, seedFeed } from "./helpers"

const nothing = { announcements: async () => null, timetable: async () => null }
const TABLES = ["line_status_history", "status_history_state", "train_history"]
const MINUTE = 60_000

const line1 = async () =>
  (await env.DB.prepare(`SELECT * FROM line_status_history WHERE line_id = '1' ORDER BY id`).all<any>()).results
const trains = async () => (await env.DB.prepare(`SELECT * FROM train_history`).all<any>()).results

describe("the service status history", () => {
  let input: ServiceStatusInput
  /** The status `minutes` from now, with train 100 as the live feed would show it. */
  const at = (minutes: number, train?: Partial<TrainRealtime>): ServiceStatusInput => {
    const nowRealMs = input.nowRealMs + minutes * MINUTE
    const key = `${input.serviceDate}#100`
    return {
      ...input,
      nowRealMs,
      nowNaiveMs: input.nowNaiveMs + minutes * MINUTE,
      snapshot: train
        ? { updatedAt: nowRealMs, feedId: "1", trains: { [key]: { routeId: "R1", latestDelayMin: 0, stations: {}, ...train } } }
        : null,
    }
  }

  beforeEach(async () => {
    bindRuntime(env)
    // Train 100 (line 1) left a minute ago; an hour's ride, on the day it belongs to even just after midnight.
    const clock = israelServiceClock(Date.now() - MINUTE)
    await seedFeed(makeFeed({ departureOffsetSec: clock.offsetSec, serviceDate: clock.serviceDate, durationSec: 3600 }))
    invalidateActiveFeedCache()
    for (const table of TABLES) await env.DB.prepare(`DELETE FROM ${table}`).run()
    input = { ...(await loadServiceStatusInput(nothing))!, serviceDate: clock.serviceDate }
  })

  it("is recorded by the gatherer, which creates the tables", async () => {
    for (const table of TABLES) await env.DB.prepare(`DROP TABLE ${table}`).run()
    const summary = await env.STATUS.getByName(STATUS_NAME).runNow("history")
    expect(summary).toEqual({ opened: 14, closed: 0, trains: 1 })
    expect(await line1()).toMatchObject([{ level: "unknown", kind: null, ended_at: null }])
    expect(await trains()).toMatchObject([
      { train_number: 100, line_id: "1", max_delay_min: null, arrival_delay_min: null, cancelled: null },
    ])
  })

  it("keeps a period while the level lasts, and the cause of the next one", async () => {
    const recorder = createHistoryRecorder(nothing)
    const onTime = { stations: { 3500: { delayMin: 0 } } }
    await recorder.write(at(0, onTime))
    expect(await recorder.write(at(1, onTime))).toEqual({ opened: 0, closed: 0, trains: 0 })
    await recorder.write(at(2, { latestDelayMin: 20, stations: { 3500: { delayMin: 18 } } }))

    const changedAt = new Date(input.nowRealMs + 2 * MINUTE).toISOString()
    expect(await line1()).toMatchObject([
      { level: "goodService", kind: null, ended_at: changedAt },
      { level: "severeDelays", kind: "delays", source: "realtime", started_at: changedAt, ended_at: null },
    ])
  })

  it("keeps a train's worst delay, its last arrival delay, and what is no longer known", async () => {
    const recorder = createHistoryRecorder(nothing)
    await recorder.write(at(0))
    await recorder.write(at(1, { latestDelayMin: 20, stations: { 3500: { delayMin: 18 } } }))
    await recorder.write(at(2, { latestDelayMin: 5, stations: { 3500: { delayMin: 4 } } }))
    await recorder.write(at(3)) // the live feed is gone
    expect(await trains()).toMatchObject([{ max_delay_min: 20, arrival_delay_min: 4, cancelled: 0 }])

    await recorder.write(at(4, { cancelled: true }))
    // A restarted recorder has nothing in memory and changes nothing either.
    await createHistoryRecorder(nothing).write(at(5))
    expect(await trains()).toMatchObject([{ max_delay_min: 20, arrival_delay_min: 4, cancelled: 1 }])
  })

  it("keeps a cancellation when the feed is swapped under the timetable check", async () => {
    const checkOf = (feedId: string, tripKey: string): TimetableCheck => ({
      updatedAt: Date.now(),
      feedId,
      window: { from: "", to: "" },
      requests: 1,
      trusted: 1,
      scheduled: 1,
      confirmed: 0,
      trains: { [tripKey]: { cancelled: true } },
      unchecked: [],
      extras: [],
      messages: [],
    })
    /** What the loader makes of a check, beside a live feed that does not show the cancelled train. */
    const withCheck = async (check: TimetableCheck): Promise<ServiceStatusInput> => {
      const loaded = (await loadServiceStatusInput({ ...nothing, timetable: async () => check }))!
      return { ...loaded, snapshot: { updatedAt: loaded.nowRealMs, feedId: "1", trains: {} } }
    }
    const { feedId } = (await getActiveFeed())!
    const recorder = createHistoryRecorder(nothing)

    await recorder.write(await withCheck(checkOf(feedId, `${input.serviceDate}#T100`)))
    expect(await trains()).toMatchObject([{ cancelled: 1 }])
    // The previous feed knew the same train under another trip id.
    await recorder.write(await withCheck(checkOf("previous", `${input.serviceDate}#OLD100`)))
    expect(await trains()).toMatchObject([{ cancelled: 1 }])
  })

  it("keeps an extra train apart from the scheduled one of its number", async () => {
    const recorder = createHistoryRecorder(nothing)
    const trip = [...input.trips.values()].find((t) => t.trainNumber === 100)!
    const extras = [{ trainNumber: 100, serviceDate: input.serviceDate, stops: trip.stops }]
    const timetable = { updatedAt: input.nowRealMs, requests: 1, trusted: 1, trains: {}, unchecked: [], extras }
    const status = { ...at(0), timetable: timetable as unknown as TimetableCheck }
    expect(await recorder.write(status)).toMatchObject({ trains: 2 })
    expect(await recorder.write(status)).toMatchObject({ trains: 0 })
    expect((await trains()).map((t) => [t.train_number, t.extra, t.line_id, t.cancelled])).toEqual([
      [100, 0, "1", null],
      [100, 1, "1", 0],
    ])
  })

  it("does not stretch a period over time nobody recorded", async () => {
    const recorder = createHistoryRecorder(nothing)
    await recorder.write(at(0))
    await recorder.write(at(30))
    expect(await line1()).toMatchObject([
      { level: "unknown", ended_at: new Date(input.nowRealMs).toISOString() },
      { level: "unknown", started_at: new Date(input.nowRealMs + 30 * MINUTE).toISOString(), ended_at: null },
    ])
  })
})
