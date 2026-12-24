/**
 * history.ts — the record of what the service status was.
 *
 * Everything the status is derived from holds only its latest state, so once a
 * minute the gatherer (status-do.ts) derives it and writes to D1 what changed:
 *
 * - line_status_history: a row per stretch of time a line spent at one level,
 *   with the disruption behind it;
 * - train_history: a row per train per service day — its worst delay, its delay
 *   at the destination, and whether it was cancelled. Trains Israel Railways ran
 *   beyond the schedule are marked `extra`; the live feed is matched to the
 *   schedule, so their delays are never known.
 *
 * What was not known is recorded as such (`unknown` periods, NULL columns), and
 * a period never spans time nobody was recording: after a gap the open periods
 * are closed at the last record. Trains that ran wholly within a gap have no row.
 *
 * `trainRecords` and `linePeriodChanges` are pure.
 */
import type { D1Database } from "@cloudflare/workers-types"

import { applySchema, db, query } from "../db"
import { logNames, logger } from "../logs"
import { type TripData, serviceDateOf } from "../requests/gtfs-route-api"
import { isSnapshotFresh } from "../siri/snapshot"
import type { TrainRealtime } from "../siri/types"
import {
  type GathererSources,
  type ServiceStatusInput,
  assignLine,
  deriveServiceStatus,
  extraTrips,
  loadServiceStatusInput,
} from "../status/service-status"
import type { LineStatus } from "../types/service-status"
import { toIsoString } from "../utils/gtfs-time"
import { usableTimetableCheck } from "./timetable"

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
}

/** Israel Railways trains don't run early; negative predictions are noise (same clamp as the planner). */
const late = (delayMin: number | null | undefined): number | null => (delayMin == null ? null : Math.max(0, delayMin))

/** `latestDelayMin` is 0 also when no station has a usable prediction; that is not a train on time. */
const isTracked = (train: TrainRealtime | undefined): train is TrainRealtime =>
  train !== undefined && Object.values(train.stations).some((s) => s.delayMin !== null)

/** Every train, scheduled or extra, on its way, or just arrived, as the sources see it now. */
export const trainRecords = (input: ServiceStatusInput): TrainRecord[] => {
  const { trips, snapshot, timetable = null, nowNaiveMs, nowRealMs } = input
  const live = isSnapshotFresh(snapshot, nowRealMs) ? snapshot : null
  const check = usableTimetableCheck(timetable, nowRealMs)
  const unchecked = new Set(check?.unchecked ?? [])

  const records: TrainRecord[] = []
  const add = (trip: TripData, extra: boolean) => {
    if (trip.stops.length < 2) return
    const first = trip.stops[0]
    const last = trip.stops[trip.stops.length - 1]
    const serviceDate = serviceDateOf(trip)
    // Under an extra train's number the live feed can only have the scheduled one.
    const train = extra ? undefined : live?.trains[`${serviceDate}#${trip.trainNumber}`]
    const tracked = isTracked(train)

    const expectedArrival = last.arrTs + (tracked ? Math.max(0, train.latestDelayMin) * 60_000 : 0)
    if (first.depTs > nowNaiveMs || nowNaiveMs > expectedArrival + AFTER_ARRIVAL_MS) return

    let cancelled: boolean | null = null
    // Being in the timetable is all that is known of an extra train.
    if (extra) cancelled = false
    else if (train?.cancelled || check?.trains[trip.tripKey]?.cancelled) cancelled = true
    // The timetable alone must not take back a cancellation the live feed reported before it went down.
    else if (tracked || (live && check && !unchecked.has(trip.tripKey))) cancelled = false

    records.push({
      serviceDate,
      trainNumber: trip.trainNumber,
      extra,
      lineId: assignLine(trip) ?? null,
      originRailId: first.railId,
      destinationRailId: last.railId,
      departureTime: toIsoString(first.depTs),
      arrivalTime: toIsoString(last.arrTs),
      delayMin: tracked && !cancelled ? late(train.latestDelayMin) : null,
      arrivalDelayMin: cancelled ? null : late(train?.stations[last.railId]?.delayMin),
      cancelled,
    })
  }
  for (const trip of trips.values()) add(trip, false)
  for (const trip of extraTrips(check)) add(trip, true)
  return records
}

// --- lines -----------------------------------------------------------------------------

export type OpenPeriod = { id: number; line_id: string; level: string }

export type LinePeriodChanges = {
  /** Periods that are over, and since when. */
  close: { id: number; endedAt: string }[]
  /** Lines that entered a new level now. */
  open: LineStatus[]
}

/** What the lines' levels now change about the open periods. */
export const linePeriodChanges = (
  openPeriods: OpenPeriod[],
  lines: LineStatus[],
  /** Real UTC ISO of the previous record; null for the first. */
  recordedAt: string | null,
  nowRealMs: number,
): LinePeriodChanges => {
  const gap = recordedAt !== null && nowRealMs - Date.parse(recordedAt) > MAX_GAP_MS
  const endedAt = gap ? recordedAt : new Date(nowRealMs).toISOString()
  const levels = new Map(lines.map((line) => [line.lineId, line.level as string]))
  // A line dropped from the catalogue has no level any more, so its period closes too.
  const lasting = gap ? [] : openPeriods.filter((p) => levels.get(p.line_id) === p.level)
  const lastingIds = new Set(lasting.map((p) => p.id))
  const lastingLines = new Set(lasting.map((p) => p.line_id))
  return {
    close: openPeriods.filter((p) => !lastingIds.has(p.id)).map((p) => ({ id: p.id, endedAt })),
    open: lines.filter((line) => !lastingLines.has(line.lineId)),
  }
}

// --- the recorder ----------------------------------------------------------------------

const TRAIN_COLUMNS = 11
/** D1 binds at most 100 parameters per statement. */
const TRAINS_PER_STATEMENT = Math.floor(100 / TRAIN_COLUMNS)

const upsertTrains = (database: D1Database, records: TrainRecord[]) => {
  const statements = []
  for (let i = 0; i < records.length; i += TRAINS_PER_STATEMENT) {
    const chunk = records.slice(i, i + TRAINS_PER_STATEMENT)
    const row = `(${Array(TRAIN_COLUMNS).fill("?").join(", ")})`
    statements.push(
      database
        .prepare(
          `INSERT INTO train_history (service_date, train_number, extra, line_id, origin_rail_id, destination_rail_id,
                                      departure_time, arrival_time, max_delay_min, arrival_delay_min, cancelled)
           VALUES ${chunk.map(() => row).join(", ")}
           ON CONFLICT (service_date, train_number, extra) DO UPDATE SET
             max_delay_min = max(coalesce(max_delay_min, excluded.max_delay_min),
                                 coalesce(excluded.max_delay_min, max_delay_min)),
             arrival_delay_min = coalesce(excluded.arrival_delay_min, arrival_delay_min),
             cancelled = coalesce(excluded.cancelled, cancelled)`,
        )
        .bind(
          ...chunk.flatMap((r) => [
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
          ]),
        ),
    )
  }
  return statements
}

export type HistorySummary = { opened: number; closed: number; trains: number }

export const createHistoryRecorder = (sources: GathererSources) => {
  let schemaApplied = false
  // What was last written per train still being followed, so an unchanged train costs no write.
  let written = new Map<string, string>()

  /** Write what `input` changes about the record: one transaction, so a failed one is simply done again. */
  const write = async (input: ServiceStatusInput, database = db()): Promise<HistorySummary> => {
    // Otherwise the tables would only appear with the next new GTFS feed (ingest/load.ts).
    if (!schemaApplied) {
      await applySchema(database)
      schemaApplied = true
    }

    const [periods, state] = await Promise.all([
      query<OpenPeriod>(`SELECT id, line_id, level FROM line_status_history WHERE ended_at IS NULL`, [], database),
      query<{ recorded_at: string }>(`SELECT recorded_at FROM status_history_state WHERE id = 1`, [], database),
    ])
    const recordedAt = state.rows[0]?.recorded_at ?? null
    const now = new Date(input.nowRealMs).toISOString()
    const { close, open } = linePeriodChanges(periods.rows, deriveServiceStatus(input).lines, recordedAt, input.nowRealMs)
    if (recordedAt && input.nowRealMs - Date.parse(recordedAt) > MAX_GAP_MS) {
      logger.warn(logNames.statusHistory.gap, { from: recordedAt, to: now })
    }

    const following = new Map<string, string>()
    const changed = new Map<string, TrainRecord>()
    for (const record of trainRecords(input)) {
      const key = `${record.serviceDate}#${record.trainNumber}#${record.extra}`
      const value = JSON.stringify(record)
      following.set(key, value)
      if (written.get(key) !== value) changed.set(key, record)
    }

    await database.batch([
      ...close.map((p) => database.prepare(`UPDATE line_status_history SET ended_at = ? WHERE id = ?`).bind(p.endedAt, p.id)),
      ...open.map((line) => {
        const worst = line.disruptions[0]
        return database
          .prepare(`INSERT INTO line_status_history (line_id, level, kind, source, reason, started_at) VALUES (?, ?, ?, ?, ?, ?)`)
          .bind(
            line.lineId,
            line.level,
            worst?.kind ?? null,
            worst?.source ?? null,
            worst?.reason ? JSON.stringify(worst.reason) : null,
            now,
          )
      }),
      ...upsertTrains(database, [...changed.values()]),
      database
        .prepare(
          `INSERT INTO status_history_state (id, recorded_at) VALUES (1, ?)
           ON CONFLICT (id) DO UPDATE SET recorded_at = excluded.recorded_at`,
        )
        .bind(now),
    ])
    written = following
    return { opened: open.length, closed: close.length, trains: changed.size }
  }

  return {
    write,
    /** Record the status as of now; null without an active feed. */
    record: async (): Promise<HistorySummary | null> => {
      const input = await loadServiceStatusInput(sources)
      return input && write(input)
    },
  }
}
