/**
 * status-history.test.ts — the service status record on workerd: the gatherer's own
 * task, and what successive records leave in a local D1.
 */
import { env } from "cloudflare:test"
import { beforeEach, describe, expect, it } from "vitest"

import { getActiveFeed, invalidateActiveFeedCache } from "../../src/db"
import { bindRuntime } from "../../src/runtime"
import { createHistoryRecorder } from "../../src/service-status/history"
import { recordNotices } from "../../src/service-status/notices"
import { type AnnouncementsState, STATUS_NAME, updatesFingerprintOf } from "../../src/service-status/state"
import type { TimetableCheck } from "../../src/service-status/timetable"
import type { TrainRealtime } from "../../src/siri/types"
import { type ServiceStatusInput, loadServiceStatusInput } from "../../src/status/service-status"
import { israelServiceClock, makeFeed, seedFeed } from "./helpers"

const nothing = { announcements: async () => null, timetable: async () => null, details: async () => null }
const TABLES = [
  "line_status_history",
  "disruption_history",
  "status_history_state",
  "train_history",
  "train_stop_history",
  "train_car_history",
  "train_change_history",
  "notice_history",
  "update_history",
]
const MINUTE = 60_000

const line1 = async () =>
  (await env.DB.prepare(`SELECT * FROM line_status_history WHERE line_id = '1' ORDER BY id`).all<any>()).results
const disruptions = async () => (await env.DB.prepare(`SELECT * FROM disruption_history ORDER BY id`).all<any>()).results
const stops = async () => (await env.DB.prepare(`SELECT * FROM train_stop_history ORDER BY extra, stop_index`).all<any>()).results
const cars = async () => (await env.DB.prepare(`SELECT * FROM train_car_history ORDER BY position`).all<any>()).results
const changes = async () =>
  (await env.DB.prepare(`SELECT * FROM train_change_history ORDER BY id`).all<any>()).results.map((c) => [
    c.kind,
    c.rail_id,
    c.value,
    c.notice_min,
  ])
const trains = async () => (await env.DB.prepare(`SELECT * FROM train_history`).all<any>()).results

describe("the service status history", () => {
  let input: ServiceStatusInput
  /** A timetable check that looked train 100 up `minutes` from now. */
  const check = (minutes: number, over: Partial<TimetableCheck> = {}): TimetableCheck => ({
    updatedAt: input.nowRealMs + minutes * MINUTE,
    feedId: "1",
    window: { from: "2000-01-01T00:00:00", to: "2100-01-01T00:00:00" },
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
  const cancelling = () => ({ trains: { [`${input.serviceDate}#T100`]: { cancelled: true as const } } })

  /** The status `minutes` from now, with train 100 as the live feed and the timetable would show it. */
  const at = (minutes: number, train?: Partial<TrainRealtime>, timetable?: Partial<TimetableCheck>): ServiceStatusInput => {
    const nowRealMs = input.nowRealMs + minutes * MINUTE
    const key = `${input.serviceDate}#100`
    return {
      ...input,
      timetable: timetable ? check(minutes, timetable) : null,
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
    expect(summary).toEqual({
      lines: { opened: 14, closed: 0 },
      disruptions: { opened: 0, closed: 0 },
      trains: 1,
      stops: 1,
      cars: 0,
      changes: 0,
    })
    expect(await line1()).toMatchObject([{ level: "unknown", kind: null, ended_at: null }])
    expect(await trains()).toMatchObject([
      { train_number: 100, line_id: "1", max_delay_min: null, arrival_delay_min: null, cancelled: null },
    ])
  })

  it("keeps a period while the level lasts, and the cause of the next one", async () => {
    const recorder = createHistoryRecorder(nothing)
    const onTime = { stations: { 3500: { delayMin: 0 } } }
    await recorder.write(at(0, onTime))
    expect(await recorder.write(at(1, onTime))).toEqual({
      lines: { opened: 0, closed: 0 },
      disruptions: { opened: 0, closed: 0 },
      trains: 0,
      stops: 0,
      cars: 0,
      changes: 0,
    })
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
    await recorder.write(at(1, { latestDelayMin: 20, stations: { 3500: { delayMin: 18 } } }, {}))
    await recorder.write(at(2, { latestDelayMin: 5, stations: { 3500: { delayMin: 4 } } }, {}))
    await recorder.write(at(3)) // both sources are gone
    expect(await trains()).toMatchObject([{ max_delay_min: 20, arrival_delay_min: 4, cancelled: 0 }])

    await recorder.write(at(4, undefined, cancelling()))
    // A restarted recorder has nothing in memory and changes nothing either.
    await createHistoryRecorder(nothing).write(at(5))
    expect(await trains()).toMatchObject([{ max_delay_min: 20, arrival_delay_min: 4, cancelled: 1 }])
  })

  it("keeps a cancellation while the live feed still predicts the train and the timetable check is gone", async () => {
    const recorder = createHistoryRecorder(nothing)
    const predicted = { latestDelayMin: 2, stations: { 3700: { delayMin: 2 }, 3500: { delayMin: 2 } } }
    await recorder.write(at(0, predicted, cancelling()))
    await recorder.write(at(5, predicted))
    expect(await trains()).toMatchObject([{ cancelled: 1 }])
    expect(await stops()).toMatchObject([{ rail_id: 3700, outcome: "cancelled", delay_min: null }])
    // Nor do the stops after it go unexplained.
    await recorder.write(at(62, predicted))
    expect(await stops()).toMatchObject([
      { rail_id: 3700, outcome: "cancelled", delay_min: null },
      { rail_id: 3500, outcome: "cancelled", delay_min: null, platform: null, scheduled_platform: 1 },
    ])
    expect((await disruptions())[0]).toMatchObject({ kind: "cancellations", source: "timetable" })
  })

  it("keeps a cancellation when the feed is swapped under the timetable check", async () => {
    /** What the loader makes of a check. */
    const withCheck = async (timetable: TimetableCheck) =>
      (await loadServiceStatusInput({ ...nothing, timetable: async () => timetable }))!
    const { feedId } = (await getActiveFeed())!
    const recorder = createHistoryRecorder(nothing)

    await recorder.write(await withCheck(check(0, { feedId, ...cancelling() })))
    expect(await trains()).toMatchObject([{ cancelled: 1 }])
    // The previous feed knew the same train under another trip id.
    const previous = { feedId: "previous", trains: { [`${input.serviceDate}#OLD100`]: { cancelled: true as const } } }
    await recorder.write(await withCheck(check(0, previous)))
    expect(await trains()).toMatchObject([{ cancelled: 1 }])
  })

  it("keeps a train's cars, all of them replaced when it is made up anew", async () => {
    const recorder = createHistoryRecorder(nothing)
    const car = (position: number, id: number) => ({
      id,
      position,
      type: "DD",
      model: "NS81",
      accessible: position === 2,
      bicycle: false,
    })
    const madeUpOf = (...list: ReturnType<typeof car>[]) => ({
      updatedAt: input.nowRealMs,
      trains: {
        [`${input.serviceDate}#100`]: {
          cars: { type: "DD", count: list.length, seats: list.length * 125, cars: list },
          platforms: {},
        },
      },
      extras: [],
    })
    expect(await recorder.write(at(0), madeUpOf(car(2, 34), car(3, 151), car(4, 212)))).toMatchObject({ cars: 3 })
    expect(await recorder.write(at(1), madeUpOf(car(2, 34), car(3, 151), car(4, 212)))).toMatchObject({ cars: 0, trains: 0 })
    // Nothing about the car now in third place is as it was.
    const other = { ...car(3, 99), type: "EMU", model: "SI", accessible: true, bicycle: true }
    await recorder.write(at(2), madeUpOf(car(2, 34), other))
    await recorder.write(at(3)) // not listed any more
    expect(await trains()).toMatchObject([{ car_type: "DD", cars: 2, seats: 250 }])
    expect(await cars()).toMatchObject([
      { train_number: 100, extra: 0, position: 2, car_id: 34, type: "DD", model: "NS81", accessible: 1, bicycle: 0 },
      { train_number: 100, extra: 0, position: 3, car_id: 99, type: "EMU", model: "SI", accessible: 1, bicycle: 1 },
    ])
  })

  it("keeps an extra train apart from the scheduled one of its number", async () => {
    const recorder = createHistoryRecorder(nothing)
    const trip = [...input.trips.values()].find((t) => t.trainNumber === 100)!
    const extras = [{ trainNumber: 100, serviceDate: input.serviceDate, stops: trip.stops }]
    const status = at(0, undefined, { extras })
    expect(await recorder.write(status)).toMatchObject({ trains: 2 })
    expect(await recorder.write(status)).toMatchObject({ trains: 0 })
    expect((await trains()).map((t) => [t.train_number, t.extra, t.line_id, t.cancelled])).toEqual([
      [100, 0, "1", 0],
      [100, 1, "1", 0],
    ])
  })

  it("keeps every disruption, with the worst level it reached", async () => {
    const recorder = createHistoryRecorder(nothing)
    const late = (delayMin: number, skipping = true): Partial<TrainRealtime> => ({
      latestDelayMin: delayMin,
      stations: { 3700: { delayMin }, 3500: skipping ? { delayMin: null, status: "cancelled" } : { delayMin } },
    })
    // It skips Herzliya, and its delay counts there; once it calls there again, the delay is a disruption of its own.
    await recorder.write(at(0, late(5)))
    await recorder.write(at(1, late(20)))
    await recorder.write(at(2, late(20, false)))
    await recorder.write(at(3, late(5, false)))
    const time = (minutes: number) => new Date(input.nowRealMs + minutes * MINUTE).toISOString()
    expect(await disruptions()).toMatchObject([
      {
        line_id: "1",
        kind: "skippedStops",
        level: "severeDelays",
        source: "realtime",
        station_ids: '["3500"]',
        started_at: time(0),
        ended_at: time(2),
      },
      { line_id: "1", kind: "delays", level: "severeDelays", station_ids: null, started_at: time(2), ended_at: time(3) },
    ])

    // One that worsens stays one row, and does not get better again in the record.
    await recorder.write(at(4, late(20)))
    await recorder.write(at(5, late(5)))
    expect((await disruptions()).map((d) => [d.level, d.ended_at === null])).toEqual([
      ["severeDelays", false],
      ["severeDelays", false],
      ["severeDelays", true],
    ])
  })

  it("keeps what a stop was when the train passed it", async () => {
    const recorder = createHistoryRecorder(nothing)
    // Not known at first, then seen calling at Savidor three minutes late.
    await recorder.write(at(0))
    expect(await stops()).toMatchObject([{ rail_id: 3700, outcome: null, delay_min: null }])
    await recorder.write(at(5, { latestDelayMin: 3, stations: { 3700: { delayMin: 3 } } }, {}))
    expect(await stops()).toMatchObject([{ rail_id: 3700, outcome: "called", delay_min: 3 }])

    // Cancelled on the way, before Herzliya; then both sources go down.
    await recorder.write(at(61, undefined, cancelling()))
    await recorder.write(at(62))
    expect(await stops()).toMatchObject([
      { rail_id: 3700, stop_index: 0, outcome: "called", delay_min: 3 },
      { rail_id: 3500, stop_index: 1, outcome: "cancelled", delay_min: null },
    ])
  })

  it("adds an extra train's delays as it goes", async () => {
    const recorder = createHistoryRecorder(nothing)
    const stopsOf100 = [...input.trips.values()].find((t) => t.trainNumber === 100)!.stops
    const extras = [{ trainNumber: 8100, serviceDate: input.serviceDate, stops: stopsOf100 }]
    const write = async (minutes: number, delays: Record<number, number>) => {
      // Herzliya's platform is only known later.
      const platforms: Record<number, number> = minutes ? { 3700: 5, 3500: 2 } : { 3700: 5 }
      const trains = { [`${input.serviceDate}#8100#extra`]: { platforms, delays } }
      const status = { ...at(minutes, undefined, { extras }), trips: new Map() }
      await recorder.write(status, { updatedAt: status.nowRealMs, trains, extras })
      return (await stops()).map((s) => [s.rail_id, s.outcome, s.delay_min, s.platform, s.scheduled_platform])
    }
    expect(await write(0, { 3700: 3, 3500: 0 })).toEqual([
      [3700, "called", null, 5, null],
      [3500, "called", null, null, null],
    ])
    await write(10, { 3700: 3, 3500: 4 })
    expect(await write(70, { 3700: 3, 3500: 4 })).toEqual([
      [3700, "called", 3, 5, null],
      [3500, "called", 4, 2, null],
    ])
    expect(await trains()).toMatchObject([{ train_number: 8100, extra: 1, max_delay_min: 4, arrival_delay_min: 4 }])
  })

  it("tells when a train arrived: as scheduled plus the delay there", async () => {
    const recorder = createHistoryRecorder(nothing)
    await recorder.write(at(80, { latestDelayMin: 18, stations: { 3700: { delayMin: 0 }, 3500: { delayMin: 18 } } }, {}))
    const [train] = await trains()
    const later = (iso: string, minutes: number) => new Date(Date.parse(`${iso}Z`) + minutes * MINUTE).toISOString().slice(0, 19)
    expect(train.actual_arrival_time).toBe(later(train.arrival_time, 18))
    expect((await stops()).map((s) => s.actual_arrival_time)).toEqual([
      later(train.departure_time, 0),
      later(train.arrival_time, 18),
    ])
    // Not known, or never happened.
    await env.DB.prepare(`UPDATE train_stop_history SET delay_min = NULL`).run()
    expect((await stops()).map((s) => s.actual_arrival_time)).toEqual([null, null])
  })

  it("keeps when each change became known, before the train leaves too", async () => {
    const recorder = createHistoryRecorder(nothing)
    const details = (platform: number) => ({
      updatedAt: 0,
      trains: { [`${input.serviceDate}#100`]: { platforms: { 3500: platform } } },
      extras: [],
    })
    const late = (delayMin: number) => ({ latestDelayMin: delayMin, stations: { 3500: { delayMin } } })
    // It leaves a minute before `at(0)`. As scheduled, there is nothing to tell.
    expect(await recorder.write(at(-100, late(0), {}), details(1))).toMatchObject({ changes: 0, trains: 0 })
    expect(await recorder.write(at(-90, late(0), {}), details(4))).toMatchObject({ changes: 1, trains: 0 })
    await recorder.write(at(-60, undefined, cancelling()), details(4))
    // Neither quiet sources nor a restart are news.
    expect(await recorder.write(at(-50))).toMatchObject({ changes: 0 })
    const restarted = createHistoryRecorder(nothing)
    expect(await restarted.write(at(-40, undefined, cancelling()), details(4))).toMatchObject({ changes: 0 })
    await restarted.write(at(-30, late(0), {}), details(4))
    await restarted.write(at(10, late(6), {}), details(4))
    await restarted.write(at(20, late(6), {}), details(4))
    await restarted.write(at(30, late(0), {}), details(4))
    const recorded = await changes()
    expect(recorded.map((c) => c.slice(0, 3))).toEqual([
      ["platform", 3500, 4],
      ["cancelled", null, 1],
      ["cancelled", null, 0],
      ["delay", null, 6],
      ["delay", null, 0],
    ])
    // From the origin, but for a stop from there: Herzliya is an hour on. Give or take the seconds the test starts at.
    const expected = [149, 59, 29, -11, -31]
    recorded.forEach((c, i) => expect(Math.abs(c[3] - expected[i])).toBeLessThanOrEqual(1))
  })

  it("keeps Israel Railways' notices word for word, and a reworded one as another", async () => {
    const message = { trainNumbers: "100,102", title: "שימו לב", message: "תקלה בתשתית החשמל", severity: 1 }
    const update = (content: string) => ({
      id: "7",
      date: "01.12.2026",
      link: null,
      stationIds: ["680"],
      he: { header: "שינויים", content },
    })
    const timetable = async () => check(0, { messages: [message] })
    const unread = async () => null
    const notices = async () => (await env.DB.prepare(`SELECT * FROM notice_history ORDER BY rowid`).all<any>()).results
    expect(await recordNotices(timetable, unread, async () => [update("עבודות תשתית")])).toEqual({ notices: 2, shown: 0 })
    await recordNotices(timetable, unread, async () => [
      { ...update("עבודות תשתית"), en: { header: "Changes", content: "Works" } },
    ])
    await recordNotices(timetable, unread, async () => [update("עבודות תשתית עד יום ראשון")])
    expect(await notices()).toMatchObject([
      { source: "timetable", content: "תקלה בתשתית החשמל", train_numbers: "100,102", update_id: null },
      { source: "updates", update_id: "7", content: "עבודות תשתית", content_en: "Works", station_ids: '["680"]' },
      { source: "updates", update_id: "7", content: "עבודות תשתית עד יום ראשון", content_en: null },
    ])
    // An update's page is kept with it, and a pop-up under its own source.
    await env.DB.prepare(`DELETE FROM notice_history`).run()
    const popup = { ...update("עקב תקלה"), id: "popup-1", popup: { from: "2026-12-30T07:08:07", to: null } }
    await recordNotices(unread, unread, async () => [{ ...update("עבודות"), details: "תחנת בנימינה תיסגר" }, popup])
    expect(await notices()).toMatchObject([
      { source: "updates", update_id: "7", content: "עבודות\n\nתחנת בנימינה תיסגר" },
      { source: "popup", update_id: "popup-1", content: "עקב תקלה" },
    ])
    // The messages are kept even when the updates cannot be fetched.
    await env.DB.prepare(`DELETE FROM notice_history`).run()
    await expect(recordNotices(timetable, unread, () => Promise.reject(new Error("HTTP 500")))).rejects.toThrow("HTTP 500")
    expect(await notices()).toMatchObject([{ source: "timetable" }])
  })

  it("keeps what the apps showed beside the original, once per wording", async () => {
    const text = (en: string) => ({ he: `${en} he`, en, ru: `${en} ru`, ar: `${en} ar` })
    const windows = [{ from: "2020-01-01T00:00:00", to: "2099-01-01T04:00:00" }]
    const state = (title: string): AnnouncementsState => ({
      fingerprint: "f",
      fetchedAt: "",
      extractedAt: "",
      model: "m",
      items: [],
      updatesFingerprint: updatesFingerprintOf("m", "f"),
      disruptions: [
        {
          id: "announcement:1",
          kind: "suspension",
          fromStationId: "5800",
          toStationId: "5900",
          stationIds: [],
          lineIds: ["2"],
          windows,
          alternatives: [],
          sourceIds: ["7"],
        },
      ],
      updates: [
        {
          id: "update:1",
          category: "disruption",
          isFault: false,
          title: text(title),
          reason: text("Infrastructure works"),
          summary: text("No trains"),
          details: [text("Free shuttles")],
          lineIds: ["2"],
          closedStationIds: ["5900"],
          windows,
          sourceIds: ["7"],
        },
        // Over: the apps no longer have it
        {
          id: "update:2",
          category: "station",
          isFault: false,
          title: text("Old"),
          summary: text("Old"),
          details: [],
          lineIds: [],
          closedStationIds: [],
          windows: [{ from: "2020-01-01T00:00:00", to: "2020-01-02T04:00:00" }],
          sourceIds: ["8"],
        },
      ],
    })
    const record = (title: string) =>
      recordNotices(
        async () => null,
        async () => state(title),
        async () => [],
      )
    const shown = async () => (await env.DB.prepare(`SELECT * FROM update_history ORDER BY rowid`).all<any>()).results
    expect(await record("Works in Ashkelon")).toEqual({ notices: 0, shown: 1 })
    await record("Works in Ashkelon")
    const [first, ...others] = await shown()
    expect(others).toEqual([])
    expect(first).toMatchObject({
      update_id: "update:1",
      notice_ids: '["7"]',
      line_ids: '["2"]',
      valid_to: "2099-01-01T04:00:00",
    })
    expect(JSON.parse(first.title)).toEqual(text("Works in Ashkelon"))
    expect(JSON.parse(first.reason)).toEqual(text("Infrastructure works"))
    expect(JSON.parse(first.closures)).toMatchObject([{ lineId: "2", section: { fromStationId: "5800", toStationId: "5900" } }])
    // Worded otherwise at another reading
    await record("Ashkelon works")
    expect((await shown()).map((row) => JSON.parse(row.title).en)).toEqual(["Works in Ashkelon", "Ashkelon works"])
    // Also when Israel Railways does not answer
    await env.DB.prepare(`DELETE FROM update_history`).run()
    const fails = recordNotices(
      async () => null,
      async () => state("Works in Ashkelon"),
      () => Promise.reject(new Error("HTTP 500")),
    )
    await expect(fails).rejects.toThrow("HTTP 500")
    expect(await shown()).toHaveLength(1)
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
