/**
 * train-history.ts — how one train did on its last days, for its page in the app.
 *
 * Read from train_stop_history (service-status/history.ts). A train is told by the clock, not by its number: the
 * same departure has another number on some days (Thursday afternoons), and two numbers now and then on one day.
 * Days compare with days of the same timetable: Sunday to Thursday, Friday, Saturday.
 */
import { query } from "../db"
import type { TrainHistory, TrainHistoryDay } from "../types/train-history"
import { readShared, writeShared } from "../utils/edge-cache"
import { addDays } from "../utils/gtfs-time"
import { israelWallClockMs } from "../utils/israel-time"

/** Two weeks of the days a train runs on */
const DAYS = 10
/** A run is written down once it is over, so a little late does no harm. */
const CACHE_SECONDS = 5 * 60

/**
 * Israel Railways gives riders the time a train pulls in as its departure, except at Tel Aviv - Savidor Center, where
 * it waits long enough that it gives the time it leaves.
 */
const SAVIDOR = 3700

export type TrainHistoryRequest = {
  from: number
  to: number
  /** Naive Israel wall clock as the apps have them, "2026-12-29T07:49:00" */
  departure: string
  arrival: string
}

type DayKind = "weekday" | "friday" | "saturday"

const dayKind = (date: string): DayKind => {
  const day = new Date(`${date}T00:00:00Z`).getUTCDay()
  if (day === 5) return "friday"
  return day === 6 ? "saturday" : "weekday"
}

/** The last `count` dates up to `today` whose timetable is that of `date`, the newest first. */
export const comparableDates = (date: string, today: string, count: number): string[] => {
  const kind = dayKind(date)
  const dates: string[] = []
  for (let day = today; dates.length < count; day = addDays(day, -1)) if (dayKind(day) === kind) dates.push(day)
  return dates
}

/** A run between the two stations on one date */
export type RecordedRun = {
  date: string
  /** Scheduled, "HH:MM" */
  arrival: string
  delay_min: number | null
  /** 1 when it didn't stop at one of the two */
  missed: number
}

/** The runs of the train arriving at `arrival`; of one whose arrival moved since, those of the only other. */
const runsOf = (runs: RecordedRun[], arrival: string): RecordedRun[] => {
  const same = runs.filter((run) => run.arrival === arrival)
  if (same.length > 0) return same
  return new Set(runs.map((run) => run.arrival)).size === 1 ? runs : []
}

/** `dates` are the newest first; the days start at the last one with a run. */
export const historyOf = (recorded: RecordedRun[], arrival: string, dates: string[]): TrainHistory => {
  const runs = runsOf(recorded, arrival)
  const newest = dates.findIndex((date) => runs.some((run) => run.date === date))
  if (newest < 0) return { schemaVersion: 1, arrivalTime: null, days: [] }
  const days = dates.slice(newest, newest + DAYS).map((date): TrainHistoryDay => {
    const ofDay = runs.filter((run) => run.date === date)
    // Of two on one day, the one that is known counts
    const arrived = ofDay.find((run) => !run.missed && run.delay_min !== null)
    const cancelled = !arrived && ofDay.length > 0 && ofDay.every((run) => run.missed)
    return { date, delayMinutes: arrived?.delay_min ?? null, cancelled }
  })
  return { schemaVersion: 1, arrivalTime: runs[0].arrival, days: days.reverse() }
}

const marks = (values: unknown[]) => values.map(() => "?").join(", ")

const recordedRuns = async ({ from, to, departure }: TrainHistoryRequest, dates: string[]): Promise<RecordedRun[]> => {
  const leaves = from === SAVIDOR ? "departure_time" : "arrival_time"
  const clock = departure.slice(11, 16)
  // After midnight it may be a train of the day before
  const serviceDates = clock < "06:00" ? [...new Set(dates.flatMap((date) => [date, addDays(date, -1)]))] : dates
  const { rows } = await query<RecordedRun>(
    // A train that was cancelled and ran at other times is a second, extra one under its number: it was as late as the
    // time between them, and its own delay
    `SELECT substr(o.${leaves}, 1, 10) AS date,
            substr(d.arrival_time, 12, 5) AS arrival,
            CASE WHEN xd.rail_id IS NULL THEN d.delay_min
                 ELSE MAX(0, CAST(ROUND((julianday(xd.actual_arrival_time) - julianday(d.arrival_time)) * 1440) AS INTEGER))
            END AS delay_min,
            CASE WHEN xd.rail_id IS NULL AND (COALESCE(o.outcome, 'called') <> 'called' OR COALESCE(d.outcome, 'called') <> 'called')
                 THEN 1 ELSE 0 END AS missed
       FROM train_stop_history o
       JOIN train_stop_history d
         ON d.service_date = o.service_date AND d.train_number = o.train_number AND d.extra = 0
        AND d.rail_id = ? AND d.stop_index > o.stop_index
       LEFT JOIN train_stop_history xo
         ON (o.outcome <> 'called' OR d.outcome <> 'called')
        AND xo.service_date = o.service_date AND xo.train_number = o.train_number AND xo.extra = 1
        AND xo.rail_id = o.rail_id AND xo.outcome = 'called'
       LEFT JOIN train_stop_history xd
         ON xd.service_date = xo.service_date AND xd.train_number = xo.train_number AND xd.extra = 1
        AND xd.rail_id = d.rail_id AND xd.stop_index > xo.stop_index AND xd.outcome = 'called'
      WHERE o.rail_id = ? AND o.extra = 0
        AND o.service_date IN (${marks(serviceDates)})
        AND o.${leaves} IN (${marks(dates)})`,
    [to, from, ...serviceDates, ...dates.map((date) => `${date}T${clock}:00`)],
  )
  return rows
}

export const getTrainHistory = async (request: TrainHistoryRequest, nowMs = Date.now()): Promise<TrainHistory> => {
  const date = request.departure.slice(0, 10)
  const clocks = [request.departure, request.arrival].map((time) => time.slice(11, 16))
  const key = ["train-history", request.from, request.to, ...clocks, dayKind(date)].join("/")
  const shared = await readShared<TrainHistory>(key)
  if (shared) return shared

  const today = new Date(israelWallClockMs(nowMs)).toISOString().slice(0, 10)
  // One more than shown: today's isn't there before it ran
  const dates = comparableDates(date, today, DAYS + 1)
  const history = historyOf(await recordedRuns(request, dates), clocks[1], dates)
  await writeShared(key, history, CACHE_SECONDS)
  return history
}
