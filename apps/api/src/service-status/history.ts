/**
 * history.ts — the record of what the service status was.
 *
 * Everything the status is derived from holds only its latest state, so once a
 * minute the gatherer (status-do.ts) derives it and writes to D1 what changed:
 *
 * - line_status_history: a row per stretch of time a line spent at one level,
 *   with the worst disruption when it began;
 * - disruption_history: a row per disruption per line, for as long as the status
 *   showed it;
 * - train_history: a row per train per service day — its worst delay, its delay
 *   at the destination, whether it was cancelled, and its type, cars and seats.
 *   Trains Israel Railways ran beyond the schedule are marked `extra`;
 * - train_car_history: a row per car of each of those trains;
 * - train_stop_history: a row per stop of each of those trains, written once the
 *   train is past it — its delay and platform there, or that it did not call;
 * - train_change_history: a row whenever something about a train became known or
 *   changed, from before it leaves, and how long before its departure that was.
 *
 * Beside that, notice_history (notices.ts) keeps what Israel Railways told passengers.
 *
 * The live feed (SIRI) gives delays only: MOT does not report cancellations or
 * changed stops in it, and keeps predicting trains that were cancelled. Whether a
 * train ran, and where it called, is Israel Railways' timetable's to say
 * (timetable.ts); without a check that looked at the train it is not known. An
 * extra train the live feed cannot have, so its delays are the timetable's too.
 *
 * What was not known is recorded as such (`unknown` periods, NULL columns), and
 * a period never spans time nobody was recording: after a gap the open periods
 * are closed at the last record. Trains that ran wholly within a gap have no row.
 *
 * Every followed train is sent to D1 each minute, and the statements themselves leave alone what is on record
 * already: D1 bills the rows written. The recorder remembers nothing of what it wrote: in production its memory does
 * not last from one minute to the next, and it could differ from the tables (a failed batch, a restore) and skip a write.
 *
 * `trainRecords`, `stopRecords`, `trainFacts` and `periodChanges` are pure.
 */
import type { D1Database, D1PreparedStatement } from "@cloudflare/workers-types"
import { sumBy, uniqBy } from "lodash"

import { config } from "../config"
import { applySchema, db, query } from "../db"
import { logNames, logger } from "../logs"
import { type TripData, serviceDateOf } from "../requests/gtfs-route-api"
import { isSnapshotFresh } from "../siri/snapshot"
import type { TrainRealtime } from "../siri/types"
import {
  type GathererSources,
  type ServiceStatusInput,
  type TripView,
  assignLine,
  deriveServiceStatus,
  extraTrips,
  loadServiceStatusInput,
  viewTrip,
} from "../status/service-status"
import { type Disruption, type DisruptionSource, type ServiceStatusLevel, compareLevels } from "../types/service-status"
import { addDays, toIsoString } from "../utils/gtfs-time"
import { type TimetableDetails, type TrainCar, type TrainDetails, trainKey, usableTimetableCheck } from "./timetable"

/** Unrecorded for longer than this, the periods open before are not assumed to have lasted. */
export const MAX_GAP_MS = 10 * 60_000
/** A train is followed this long past its expected arrival, for its last delay to settle. */
const AFTER_ARRIVAL_MS = 15 * 60_000

// --- trains ----------------------------------------------------------------------------

export type TrainRecord = {
  serviceDate: string
  trainNumber: number
  /** Not in the schedule. May share its number with a scheduled train: a retimed one is cancelled there and extra here. */
  extra: boolean
  lineId: string | null
  originRailId: number
  destinationRailId: number
  departureTime: string
  arrivalTime: string
  /** The delay right now; the table keeps the worst. Null when the train is not tracked live. */
  delayMin: number | null
  arrivalDelayMin: number | null
  /** Null when no source can tell right now, which leaves what was recorded before. */
  cancelled: boolean | null
  /** What it is made up of; null while not known, likewise. */
  carType: string | null
  cars: number | null
  seats: number | null
}

/** Israel Railways trains don't run early; negative predictions are noise (same clamp as the planner). */
const late = (delayMin: number | null | undefined): number | null => (delayMin == null ? null : Math.max(0, delayMin))

/** `latestDelayMin` is 0 also when no station has a usable prediction; that is not a train on time. */
const isTracked = (train: TrainRealtime | undefined): train is TrainRealtime =>
  train !== undefined && Object.values(train.stations).some((s) => s.delayMin !== null)

/** What is known beside the status's own input. */
export type HistoryContext = {
  details?: TimetableDetails | null
  /** Trains already on record as cancelled, by `trainKey`. */
  cancelled?: ReadonlySet<string>
}

type FollowedTrain = {
  trip: TripData
  extra: boolean
  serviceDate: string
  /** What the live feed has on the train, whether or not it predicts anything; for an extra train, the timetable. */
  live: TrainRealtime | undefined
  tracked: boolean
  view: TripView
  cancelled: boolean | null
  details: TrainDetails | undefined
}

/** An extra train's delays in the live feed's terms: the one at the next station it has a delay for is its latest. */
const extraRealtime = (trip: TripData, delays: Record<number, number>, nowNaiveMs: number): TrainRealtime => {
  const known = trip.stops.filter((s) => delays[s.railId] !== undefined)
  const next = known.find((s) => s.arrTs + delays[s.railId] * 60_000 >= nowNaiveMs) ?? known[known.length - 1]
  return {
    routeId: "",
    latestDelayMin: next ? delays[next.railId] : 0,
    stations: Object.fromEntries(known.map((s) => [s.railId, { delayMin: delays[s.railId] }])),
  }
}

/** Every train, scheduled or extra, on its way, just arrived, or leaving within `aheadMs`, as the sources see it now. */
const followedTrains = (input: ServiceStatusInput, context: HistoryContext, aheadMs = 0): FollowedTrain[] => {
  const { trips, snapshot, timetable = null, nowNaiveMs, nowRealMs } = input
  const live = isSnapshotFresh(snapshot, nowRealMs) ? snapshot : null
  const check = usableTimetableCheck(timetable, nowRealMs)
  const unchecked = new Set(check?.unchecked ?? [])

  const followed: FollowedTrain[] = []
  const add = (trip: TripData, extra: boolean) => {
    if (trip.stops.length < 2) return
    const serviceDate = serviceDateOf(trip)
    const key = trainKey({ serviceDate, trainNumber: trip.trainNumber, extra })
    const details = context.details?.trains[key]
    // Under an extra train's number the live feed can only have the scheduled one.
    const train = extra
      ? extraRealtime(trip, details?.delays ?? {}, nowNaiveMs)
      : live?.trains[`${serviceDate}#${trip.trainNumber}`]
    const tracked = isTracked(train)
    const view = viewTrip(trip, train, extra ? undefined : check?.trains[trip.tripKey], nowNaiveMs)
    if (view.startTs > nowNaiveMs + aheadMs || nowNaiveMs > view.endTs + AFTER_ARRIVAL_MS) return

    // A live delay is no evidence that the train ran. Only being in the timetable is: always so for an extra train,
    // and for a scheduled one when the check looked it up (a late train is followed for longer than it is checked).
    const vouched =
      extra ||
      (check !== null &&
        !unchecked.has(trip.tripKey) &&
        toIsoString(trip.stops[trip.stops.length - 1].arrTs) >= check.window.from &&
        toIsoString(view.startTs) <= check.window.to)
    let cancelled: boolean | null = null
    if (view.cancelled) cancelled = true
    else if (vouched) cancelled = false
    // Nothing looks at it any more, so it still is; its stops ahead would otherwise go unexplained.
    else if (context.cancelled?.has(key)) cancelled = true

    followed.push({ trip, extra, serviceDate, live: train, tracked, view, cancelled, details })
  }
  for (const trip of trips.values()) add(trip, false)
  // The details follow an extra train to its end, but are only as good as the check they came with.
  const extras = check && context.details?.updatedAt === check.updatedAt ? context.details.extras : check?.extras
  for (const trip of extraTrips(extras ?? [])) add(trip, true)
  return followed
}

export const trainRecords = (input: ServiceStatusInput, context: HistoryContext = {}): TrainRecord[] =>
  followedTrains(input, context).map(({ trip, extra, serviceDate, live, tracked, view, cancelled, details }) => {
    const first = trip.stops[0]
    const last = trip.stops[trip.stops.length - 1]
    return {
      serviceDate,
      trainNumber: trip.trainNumber,
      extra,
      lineId: assignLine(trip) ?? null,
      originRailId: first.railId,
      destinationRailId: last.railId,
      departureTime: toIsoString(first.depTs),
      arrivalTime: toIsoString(last.arrTs),
      delayMin: tracked && !cancelled ? view.delayMin : null,
      arrivalDelayMin: cancelled ? null : late(live?.stations[last.railId]?.delayMin),
      cancelled,
      carType: details?.cars?.type ?? null,
      cars: details?.cars?.count ?? null,
      seats: details?.cars?.seats ?? null,
    }
  })

// --- stops -----------------------------------------------------------------------------

/** `cutOff`: beyond where a train ending short of its destination ended. */
export type StopOutcome = "called" | "skipped" | "cutOff" | "cancelled"

export type StopRecord = {
  serviceDate: string
  trainNumber: number
  extra: boolean
  railId: number
  /** Position along the run, from 0. */
  stopIndex: number
  arrivalTime: string
  departureTime: string
  /** Null when never predicted, and where the train did not call. */
  delayMin: number | null
  /** Null when no source could tell. */
  outcome: StopOutcome | null
  /** Where it called, and where it usually does; null when not known. An extra train has no usual one. */
  platform: number | null
  scheduledPlatform: number | null
}

/**
 * The stops the followed trains are past, by the schedule and their delay: only then is the last
 * prediction what happened. A train that will not call somewhere is past it at the same time.
 */
export const stopRecords = (input: ServiceStatusInput, context: HistoryContext = {}): StopRecord[] =>
  followedTrains(input, context).flatMap(({ trip, extra, serviceDate, live, view, cancelled, details }) => {
    const endIndex =
      view.curtailedTo === undefined ? trip.stops.length - 1 : trip.stops.findIndex((s) => s.railId === view.curtailedTo)

    return trip.stops.flatMap((stop, stopIndex): StopRecord[] => {
      let outcome: StopOutcome | null = cancelled === false ? "called" : null
      if (cancelled) outcome = "cancelled"
      else if (stopIndex > endIndex) outcome = "cutOff"
      else if (view.skipped.includes(stop.railId)) outcome = "skipped"

      const mayHaveCalled = outcome === "called" || outcome === null
      const station = mayHaveCalled ? live?.stations[stop.railId] : undefined
      const delayMin = late(station?.delayMin)
      const leavesAt = stopIndex === trip.stops.length - 1 ? stop.arrTs : stop.depTs
      // The delay still predicted for a cancelled train holds nothing up.
      const lateBy = cancelled ? 0 : (delayMin ?? view.delayMin)
      const passed = leavesAt + lateBy * 60_000 <= input.nowNaiveMs
      // An extra train may drop out of the timetable searches at any time, so its stops are all put down as it leaves.
      if (!passed && !extra) return []

      return [
        {
          serviceDate,
          trainNumber: trip.trainNumber,
          extra,
          railId: stop.railId,
          stopIndex,
          arrivalTime: toIsoString(stop.arrTs),
          departureTime: toIsoString(stop.depTs),
          delayMin: passed ? delayMin : null,
          outcome,
          // The timetable shows a changed platform where the live feed keeps the usual one, but lacks some altogether.
          platform: mayHaveCalled ? (details?.platforms[stop.railId] ?? station?.platform ?? null) : null,
          scheduledPlatform: extra ? null : stop.platform || null,
        },
      ]
    })
  })

// --- changes ---------------------------------------------------------------------------

export type TrainFactKind = "cancelled" | "added" | "skipped" | "endsAt" | "platform" | "delay"

/** One thing known about a train right now that can change. */
export type TrainFact = {
  serviceDate: string
  trainNumber: number
  extra: boolean
  kind: TrainFactKind
  /** The stop concerned; null for the train as a whole. */
  railId: number | null
  /** See train_change_history (schema.sql). */
  value: number
  /** What it is by the schedule: no news unless something else was recorded before. */
  scheduled: number
  /** Minutes until the scheduled departure, from the stop concerned or else the origin; negative after it. */
  noticeMin: number
}

/**
 * What is known of each train from `aheadMs` before it leaves. What no source can tell right now is left out, so a
 * source gone quiet changes nothing; so are the stops behind the train, where nothing is news to anyone.
 */
export const trainFacts = (input: ServiceStatusInput, context: HistoryContext, aheadMs: number): TrainFact[] =>
  followedTrains(input, context, aheadMs).flatMap(({ trip, extra, serviceDate, tracked, view, cancelled, details }) => {
    const { nowNaiveMs } = input
    const last = trip.stops[trip.stops.length - 1]
    const facts: TrainFact[] = []
    const add = (kind: TrainFactKind, value: number, scheduled: number, stop?: TripData["stops"][number]) =>
      facts.push({
        serviceDate,
        trainNumber: trip.trainNumber,
        extra,
        kind,
        railId: stop?.railId ?? null,
        value,
        scheduled,
        noticeMin: Math.floor(((stop ?? trip.stops[0]).depTs - nowNaiveMs) / 60_000),
      })

    if (extra) add("added", 1, 0)
    if (cancelled !== null) add("cancelled", Number(cancelled), 0)
    if (cancelled) return facts

    if (tracked) add("delay", view.delayMin, 0)
    if (view.curtailedTo !== undefined) add("endsAt", view.curtailedTo, last.railId)
    else if (cancelled === false) add("endsAt", last.railId, last.railId)
    for (const stop of trip.stops) {
      if (stop.depTs + view.delayMin * 60_000 < nowNaiveMs) continue
      if (view.skipped.includes(stop.railId)) {
        add("skipped", 1, 0, stop)
        continue
      }
      if (cancelled === false) add("skipped", 0, 0, stop)
      // The timetable's only: the live feed often keeps the usual platform, so going by either in turn would look like
      // changes back and forth.
      const platform = details?.platforms[stop.railId]
      if (!extra && platform && stop.platform) add("platform", platform, stop.platform, stop)
    }
    return facts
  })

const factKey = (fact: Pick<TrainFact, "serviceDate" | "trainNumber" | "extra" | "kind" | "railId">): string =>
  `${trainKey(fact)}|${fact.kind}|${fact.railId ?? ""}`

// --- periods ---------------------------------------------------------------------------

const isGap = (recordedAt: string | null, nowRealMs: number): recordedAt is string =>
  recordedAt !== null && nowRealMs - Date.parse(recordedAt) > MAX_GAP_MS

export type PeriodChanges<P, T> = {
  /** Periods that are over. */
  close: P[]
  /** When they ended: now, or after a gap when they were last seen. */
  endedAt: string
  /** What began now. */
  open: T[]
  /** What goes on, with the period it is in. */
  lasting: { period: P; current: T }[]
}

/** What is true now against the periods still open, matched by key. */
export const periodChanges = <P, T>(
  openPeriods: P[],
  current: T[],
  keys: { period: (period: P) => string; current: (current: T) => string },
  /** Real UTC ISO of the previous record; null for the first. */
  recordedAt: string | null,
  nowRealMs: number,
): PeriodChanges<P, T> => {
  const gap = isGap(recordedAt, nowRealMs)
  // By key also so that two of the same open one period.
  const starting = new Map(current.map((item) => [keys.current(item), item]))
  const close: P[] = []
  const lasting: { period: P; current: T }[] = []
  for (const period of openPeriods) {
    const item = gap ? undefined : starting.get(keys.period(period))
    if (item === undefined) {
      close.push(period)
    } else {
      lasting.push({ period, current: item })
      starting.delete(keys.period(period))
    }
  }
  return { close, endedAt: gap ? recordedAt : new Date(nowRealMs).toISOString(), open: [...starting.values()], lasting }
}

type OpenLinePeriod = { id: number; line_id: string; level: string }
type OpenDisruption = { id: number; line_id: string; disruption_id: string; level: ServiceStatusLevel }
type LineDisruption = { lineId: string; disruption: Disruption }

/**
 * Where a disruption was seen. The status calls everything its trains show `realtime`, but what the live feed
 * does not have of any of them came from the timetable check.
 */
export const sourceOf = (disruption: Disruption, input: ServiceStatusInput): DisruptionSource => {
  if (disruption.source !== "realtime" || disruption.kind === "delays") return disruption.source
  const live = isSnapshotFresh(input.snapshot, input.nowRealMs) ? input.snapshot : null
  const seenLive = disruption.trains.some(({ trainNumber, departureTime }) => {
    const train = live?.trains[`${departureTime.slice(0, 10)}#${trainNumber}`]
    if (!train) return false
    if (disruption.kind === "curtailment") return train.liveDestRailId !== undefined
    if (disruption.partlyCancelled && train.liveDestRailId !== undefined) return true
    if (disruption.kind === "skippedStops") return Object.values(train.stations).some((s) => s.status === "cancelled")
    return train.cancelled === true
  })
  return seenLive ? "realtime" : "timetable"
}

const reasonOf = (disruption: Disruption | undefined): string | null =>
  disruption?.reason ? JSON.stringify(disruption.reason) : null

// --- the recorder ----------------------------------------------------------------------

type Scalar = string | number | null

/** D1 binds at most 100 parameters per statement. */
const MAX_PARAMS = 100

/** Multi-row upserts of `rows`, as few statements as the parameter limit allows. */
const upserts = (database: D1Database, table: string, columns: string[], onConflict: string, rows: Scalar[][]) => {
  const perStatement = Math.floor(MAX_PARAMS / columns.length)
  const placeholders = `(${columns.map(() => "?").join(", ")})`
  const statements: D1PreparedStatement[] = []
  for (let i = 0; i < rows.length; i += perStatement) {
    const chunk = rows.slice(i, i + perStatement)
    const values = chunk.map(() => placeholders).join(", ")
    statements.push(
      database
        .prepare(`INSERT INTO ${table} (${columns.join(", ")}) VALUES ${values} ON CONFLICT ${onConflict}`)
        .bind(...chunk.flat()),
    )
  }
  return statements
}

/**
 * An upsert's update to `values` (SQL, by column), of only the rows it changes anything about. SET and WHERE are made
 * from the same expressions, so a row passed over is one the update would have left as it is.
 */
const updateChanged = (values: Record<string, string>) => {
  const columns = Object.entries(values)
  return `DO UPDATE SET ${columns.map(([column, value]) => `${column} = ${value}`).join(", ")}
          WHERE ${columns.map(([column, value]) => `${column} IS NOT (${value})`).join(" OR ")}`
}

const upsertTrains = (database: D1Database, records: TrainRecord[]) =>
  upserts(
    database,
    "train_history",
    [
      "service_date",
      "train_number",
      "extra",
      "line_id",
      "origin_rail_id",
      "destination_rail_id",
      "departure_time",
      "arrival_time",
      "max_delay_min",
      "arrival_delay_min",
      "cancelled",
      "car_type",
      "cars",
      "seats",
    ],
    `(service_date, train_number, extra) ${updateChanged({
      max_delay_min: `max(coalesce(max_delay_min, excluded.max_delay_min), coalesce(excluded.max_delay_min, max_delay_min))`,
      arrival_delay_min: `coalesce(excluded.arrival_delay_min, arrival_delay_min)`,
      cancelled: `coalesce(excluded.cancelled, cancelled)`,
      car_type: `coalesce(excluded.car_type, car_type)`,
      cars: `coalesce(excluded.cars, cars)`,
      seats: `coalesce(excluded.seats, seats)`,
    })}`,
    records.map((r) => [
      r.serviceDate,
      r.trainNumber,
      Number(r.extra),
      r.lineId,
      r.originRailId,
      r.destinationRailId,
      r.departureTime,
      r.arrivalTime,
      r.delayMin,
      r.arrivalDelayMin,
      r.cancelled === null ? null : Number(r.cancelled),
      r.carType,
      r.cars,
      r.seats,
    ]),
  )

type CarsRecord = { serviceDate: string; trainNumber: number; extra: boolean; cars: TrainCar[] }

/** A train's cars are on record as a whole: a changed make-up leaves none of the old ones behind. */
const replaceCars = (database: D1Database, records: CarsRecord[]) => [
  ...records.map((r) =>
    database
      .prepare(
        `DELETE FROM train_car_history WHERE service_date = ? AND train_number = ? AND extra = ?
         AND position NOT IN (SELECT value FROM json_each(?))`,
      )
      .bind(r.serviceDate, r.trainNumber, Number(r.extra), JSON.stringify(r.cars.map((car) => car.position))),
  ),
  ...upserts(
    database,
    "train_car_history",
    ["service_date", "train_number", "extra", "position", "car_id", "type", "model", "accessible", "bicycle"],
    `(service_date, train_number, extra, position) ${updateChanged({
      car_id: `excluded.car_id`,
      type: `excluded.type`,
      model: `excluded.model`,
      accessible: `excluded.accessible`,
      bicycle: `excluded.bicycle`,
    })}`,
    records.flatMap((r) =>
      // Of two cars listed at one position the first counts; both would overwrite each other every time.
      uniqBy(r.cars, (car) => car.position).map((car) => [
        r.serviceDate,
        r.trainNumber,
        Number(r.extra),
        car.position,
        car.id,
        car.type,
        car.model,
        Number(car.accessible),
        Number(car.bicycle),
      ]),
    ),
  ),
]

/** What the outcome of a stop already on record becomes; see `upsertStops`. */
const STOP_OUTCOME = `CASE WHEN outcome IS NULL OR (outcome = 'called' AND delay_min IS NULL)
                      THEN coalesce(excluded.outcome, outcome) ELSE outcome END`

/**
 * What a stop was when the train passed it stands: a train cancelled further on did call here, and a
 * source gone quiet since changes nothing. Only a call nobody saw (no delay known) may still be corrected.
 */
const upsertStops = (database: D1Database, records: StopRecord[]) =>
  upserts(
    database,
    "train_stop_history",
    [
      "service_date",
      "train_number",
      "extra",
      "rail_id",
      "stop_index",
      "arrival_time",
      "departure_time",
      "delay_min",
      "outcome",
      "platform",
      "scheduled_platform",
    ],
    `(service_date, train_number, extra, rail_id) ${updateChanged({
      outcome: STOP_OUTCOME,
      delay_min: `CASE WHEN coalesce(${STOP_OUTCOME}, 'called') = 'called' THEN coalesce(excluded.delay_min, delay_min) END`,
      platform: `CASE WHEN coalesce(${STOP_OUTCOME}, 'called') = 'called' THEN coalesce(excluded.platform, platform) END`,
    })}`,
    records.map((r) => [
      r.serviceDate,
      r.trainNumber,
      Number(r.extra),
      r.railId,
      r.stopIndex,
      r.arrivalTime,
      r.departureTime,
      r.delayMin,
      r.outcome,
      r.platform,
      r.scheduledPlatform,
    ]),
  )

const insertChanges = (database: D1Database, facts: TrainFact[], seenAt: string) =>
  upserts(
    database,
    "train_change_history",
    ["service_date", "train_number", "extra", "kind", "rail_id", "value", "seen_at", "notice_min"],
    `DO NOTHING`,
    facts.map((f) => [f.serviceDate, f.trainNumber, Number(f.extra), f.kind, f.railId, f.value, seenAt, f.noticeMin]),
  )

/** The last recorded value of everything that ever changed about the trains of `since` and later, by `factKey`. */
const lastChanges = async (database: D1Database, since: string): Promise<Map<string, number>> => {
  // SQLite takes the other columns from the row with the max.
  const { rows } = await query<{
    service_date: string
    train_number: number
    extra: number
    kind: TrainFactKind
    rail_id: number | null
    value: number
  }>(
    `SELECT service_date, train_number, extra, kind, rail_id, value, max(id) FROM train_change_history
     WHERE service_date >= ? GROUP BY service_date, train_number, extra, kind, rail_id`,
    [since],
    database,
  )
  return new Map(
    rows.map((r) => [
      factKey({
        serviceDate: r.service_date,
        trainNumber: r.train_number,
        extra: r.extra === 1,
        kind: r.kind,
        railId: r.rail_id,
      }),
      r.value,
    ]),
  )
}

export type HistorySummary = {
  lines: { opened: number; closed: number }
  disruptions: { opened: number; closed: number }
  /** Rows added or changed, of trains, their stops and their cars (those taken off the record too). */
  trains: number
  stops: number
  cars: number
  /** Things that became known about a train, or changed. */
  changes: number
}

export type HistorySources = GathererSources & { details: () => Promise<TimetableDetails | null> }

export const createHistoryRecorder = (sources: HistorySources) => {
  let schemaApplied = false

  /** Write what `input` changes about the record: one transaction, so a failed one is simply done again. */
  const write = async (
    input: ServiceStatusInput,
    details: TimetableDetails | null = null,
    database = db(),
  ): Promise<HistorySummary> => {
    // Otherwise the tables would only appear with the next new GTFS feed (ingest/load.ts).
    if (!schemaApplied) {
      await applySchema(database)
      schemaApplied = true
    }

    const [openLines, openDisruptions, state, cancelledTrains] = await Promise.all([
      query<OpenLinePeriod>(`SELECT id, line_id, level FROM line_status_history WHERE ended_at IS NULL`, [], database),
      query<OpenDisruption>(
        `SELECT id, line_id, disruption_id, level FROM disruption_history WHERE ended_at IS NULL`,
        [],
        database,
      ),
      query<{ recorded_at: string }>(`SELECT recorded_at FROM status_history_state WHERE id = 1`, [], database),
      query<{ service_date: string; train_number: number }>(
        `SELECT service_date, train_number FROM train_history WHERE service_date >= ? AND extra = 0 AND cancelled = 1`,
        [addDays(input.serviceDate, -1)],
        database,
      ),
    ])
    const recordedAt = state.rows[0]?.recorded_at ?? null
    const now = new Date(input.nowRealMs).toISOString()
    if (isGap(recordedAt, input.nowRealMs)) logger.warn(logNames.statusHistory.gap, { from: recordedAt, to: now })

    const statuses = deriveServiceStatus(input).lines
    const lines = periodChanges(
      openLines.rows,
      statuses,
      { period: (p) => `${p.line_id}|${p.level}`, current: (line) => `${line.lineId}|${line.level}` },
      recordedAt,
      input.nowRealMs,
    )
    const disruptions = periodChanges(
      openDisruptions.rows,
      statuses.flatMap(({ lineId, disruptions }) => disruptions.map((disruption): LineDisruption => ({ lineId, disruption }))),
      { period: (p) => `${p.line_id}|${p.disruption_id}`, current: (d) => `${d.lineId}|${d.disruption.id}` },
      recordedAt,
      input.nowRealMs,
    )
    const worsened = disruptions.lasting.filter((d) => compareLevels(d.current.disruption.level, d.period.level) > 0)

    const context: HistoryContext = {
      details,
      cancelled: new Set(
        cancelledTrains.rows.map((t) => trainKey({ serviceDate: t.service_date, trainNumber: t.train_number, extra: false })),
      ),
    }
    const trainsNow = trainRecords(input, context)
    const trains = upsertTrains(database, trainsNow)
    const stops = upsertStops(database, stopRecords(input, context))
    const cars = replaceCars(
      database,
      trainsNow.flatMap(({ serviceDate, trainNumber, extra }): CarsRecord[] => {
        const known = details?.trains[trainKey({ serviceDate, trainNumber, extra })]?.cars
        return known ? [{ serviceDate, trainNumber, extra, cars: known.cars }] : []
      }),
    )

    const known = await lastChanges(database, addDays(input.serviceDate, -1))
    const changes = trainFacts(input, context, config.timetableWindowMinutes * 60_000).filter(
      (fact) => fact.value !== (known.get(factKey(fact)) ?? fact.scheduled),
    )

    const statements = [
      ...lines.close.map((p) =>
        database.prepare(`UPDATE line_status_history SET ended_at = ? WHERE id = ?`).bind(lines.endedAt, p.id),
      ),
      ...lines.open.map((line) => {
        const worst = line.disruptions[0]
        return database
          .prepare(`INSERT INTO line_status_history (line_id, level, kind, source, reason, started_at) VALUES (?, ?, ?, ?, ?, ?)`)
          .bind(line.lineId, line.level, worst?.kind ?? null, worst ? sourceOf(worst, input) : null, reasonOf(worst), now)
      }),
      ...disruptions.close.map((p) =>
        database.prepare(`UPDATE disruption_history SET ended_at = ? WHERE id = ?`).bind(disruptions.endedAt, p.id),
      ),
      ...worsened.map((d) =>
        database.prepare(`UPDATE disruption_history SET level = ? WHERE id = ?`).bind(d.current.disruption.level, d.period.id),
      ),
      ...disruptions.open.map(({ lineId, disruption }) =>
        database
          .prepare(
            `INSERT INTO disruption_history (line_id, disruption_id, kind, source, level, station_ids, reason, started_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .bind(
            lineId,
            disruption.id,
            disruption.kind,
            sourceOf(disruption, input),
            disruption.level,
            disruption.section ? JSON.stringify(disruption.section.stationIds) : null,
            reasonOf(disruption),
            now,
          ),
      ),
      ...trains,
      ...stops,
      ...cars,
      ...insertChanges(database, changes, now),
      database
        .prepare(
          `INSERT INTO status_history_state (id, recorded_at) VALUES (1, ?)
           ON CONFLICT (id) DO UPDATE SET recorded_at = excluded.recorded_at`,
        )
        .bind(now),
    ]
    const results = await database.batch(statements)
    const rowsChanged = (of: D1PreparedStatement[]) => {
      const first = statements.indexOf(of[0])
      return sumBy(results.slice(first, first + of.length), (result) => result.meta.changes)
    }
    return {
      lines: { opened: lines.open.length, closed: lines.close.length },
      disruptions: { opened: disruptions.open.length, closed: disruptions.close.length },
      trains: rowsChanged(trains),
      stops: rowsChanged(stops),
      cars: rowsChanged(cars),
      changes: changes.length,
    }
  }

  return {
    write,
    /** Record the status as of now; null without an active feed. */
    record: async (): Promise<HistorySummary | null> => {
      const [input, details] = await Promise.all([loadServiceStatusInput(sources), sources.details()])
      return input && write(input, details)
    },
  }
}
