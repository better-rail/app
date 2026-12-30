/**
 * added-stops.ts — which trains an announced "some trains will also stop at …" is about.
 *
 * Israel Railways says that several trains get an extra stop for an event, and never which. Its timetable does: they
 * are the trains that call at the station while the change lasts, and on the same weekdays outside it run past.
 * The GTFS feed covers about ten days, so they can only be told apart near either end of the change. What was found is
 * therefore kept (AnnouncedUpdate.addedStops), and another look is taken only when there is a new feed.
 */
import { stationsObject } from "../data/stations"
import { type ActiveFeed, getActiveFeed, query } from "../db"
import { logNames, logger } from "../logs"
import type { LocalizedText } from "../types/service-status"
import { SECONDS_PER_DAY, formatOffset, serviceMidnightMs } from "../utils/gtfs-time"
import { type UpdateWindow, windowStartMs } from "./extraction"
import type { AnnouncedUpdate } from "./updates"

/** A train that stops where it otherwise does not. */
export type AddedStop = {
  trainNumber: number
  stationId: string
  /** "HH:MM", when it leaves the station. */
  time: string
  /** The train's own first and last stations. */
  fromStationId: string
  toStationId: string
}

/** What is known of an update's trains, and the feed it was last looked for in. */
export type AddedStops = { feedId: string; stationIds: string[]; trains: AddedStop[] }

/** A run of a train on one service date. */
export type Run = { trainNumber: number; date: string }
/** A run that calls at the station. */
export type Call = Run & { tripId: string; offsetSec: number }

/** More trains than this is another timetable, not a few stops for an event. */
const MAX_TRAINS = 8

/** Trains that call there during the change only: more than this and the whole timetable is another. */
const MAX_CANDIDATES = 80

const weekday = (date: string): number => new Date(serviceMidnightMs(date)).getUTCDay()

/** By when it calls: a train of the last evening can call after midnight, and be of the next day already. */
const isDuring = (date: string, offsetSec: number, windows: UpdateWindow[]): boolean => {
  const at = serviceMidnightMs(date) + offsetSec * 1000
  return windows.some((w) => windowStartMs(w) <= at && (w.to === null || at < Date.parse(`${w.to}Z`)))
}

/** The trains that call there during the change, and on no like weekday outside it. */
const candidatesOf = (calls: Call[], windows: UpdateWindow[]): number[] =>
  [...new Set(calls.map((c) => c.trainNumber))].filter((trainNumber) => {
    const own = calls.filter((c) => c.trainNumber === trainNumber)
    const weekdays = new Set(own.filter((c) => isDuring(c.date, c.offsetSec, windows)).map((c) => weekday(c.date)))
    return weekdays.size > 0 && own.every((c) => isDuring(c.date, c.offsetSec, windows) || !weekdays.has(weekday(c.date)))
  })

/**
 * The calls that are there for the change only, one per train: it has to stop on every date it runs on during the
 * change, and on no like weekday outside it, on one of which at least it has to run.
 */
export const addedCalls = (calls: Call[], runs: Run[], windows: UpdateWindow[]): Call[] => {
  const added: Call[] = []
  for (const trainNumber of candidatesOf(calls, windows)) {
    const own = calls.filter((c) => c.trainNumber === trainNumber)
    const isIn = (r: Run) => isDuring(r.date, own[0].offsetSec, windows)
    const callDates = new Set(own.map((c) => c.date))
    const during = runs.filter((r) => r.trainNumber === trainNumber && isIn(r))
    const weekdays = new Set(during.map((r) => weekday(r.date)))
    const outside = runs.filter((r) => r.trainNumber === trainNumber && !isIn(r) && weekdays.has(weekday(r.date)))
    if (during.length === 0 || !during.every((r) => callDates.has(r.date))) continue
    if (outside.length === 0 || outside.some((r) => callDates.has(r.date))) continue
    added.push(own.find(isIn)!)
  }
  return added.length > MAX_TRAINS ? [] : added.sort((a, b) => nightOrder(a) - nightOrder(b))
}

/** From four in the morning on, so that a train after midnight comes after those of the evening. */
const nightOrder = ({ offsetSec }: Call) => (offsetSec - 4 * 3600 + SECONDS_PER_DAY) % SECONDS_PER_DAY

const marks = (values: unknown[]) => values.map(() => "?").join(", ")

const findAt = async (feedId: string, stationId: string, windows: UpdateWindow[]): Promise<AddedStop[]> => {
  const { rows: calls } = await query<Call>(
    `SELECT t.train_number AS trainNumber, cd.service_date AS date, st.trip_id AS tripId, st.dep_offset_sec AS offsetSec
       FROM stop_times st
       JOIN trips t           ON t.feed_id = st.feed_id AND t.trip_id = st.trip_id
       JOIN calendar_dates cd ON cd.feed_id = t.feed_id AND cd.service_id = t.service_id
      WHERE st.feed_id = ? AND st.rail_id = ?
      ORDER BY cd.service_date`,
    [feedId, Number(stationId)],
  )
  const candidates = candidatesOf(calls, windows)
  if (candidates.length === 0 || candidates.length > MAX_CANDIDATES) return []
  const { rows: runs } = await query<Run>(
    `SELECT t.train_number AS trainNumber, cd.service_date AS date
       FROM trips t
       JOIN calendar_dates cd ON cd.feed_id = t.feed_id AND cd.service_id = t.service_id
      WHERE t.feed_id = ? AND t.train_number IN (${marks(candidates)})`,
    [feedId, ...candidates],
  )
  const added = addedCalls(calls, runs, windows)
  if (added.length === 0) return []
  const { rows: stops } = await query<{ tripId: string; railId: number }>(
    `SELECT trip_id AS tripId, rail_id AS railId FROM stop_times
      WHERE feed_id = ? AND rail_id IS NOT NULL AND trip_id IN (${marks(added)})
      ORDER BY trip_id, stop_sequence`,
    [feedId, ...added.map((c) => c.tripId)],
  )
  return added.map((c) => {
    const own = stops.filter((s) => s.tripId === c.tripId)
    return {
      trainNumber: c.trainNumber,
      stationId,
      time: formatOffset(c.offsetSec % SECONDS_PER_DAY).slice(0, 5),
      fromStationId: String(own[0].railId),
      toStationId: String(own[own.length - 1].railId),
    }
  })
}

const sameStations = (a: string[], b: string[]) => a.length === b.length && a.every((id) => b.includes(id))

/**
 * The updates with the trains behind their added stops, as far as the timetable tells. What `previous` found stays
 * until a newer feed says otherwise, and a feed that does not say takes nothing back. A failure costs the trains only.
 */
export const withAddedStops = async (
  updates: AnnouncedUpdate[],
  previous: AnnouncedUpdate[] = [],
  activeFeed: () => Promise<ActiveFeed | null> = getActiveFeed,
  find: typeof findAt = findAt,
): Promise<AnnouncedUpdate[]> => {
  if (!updates.some((u) => u.addedStopStationIds?.length)) return updates
  const feed = await activeFeed().catch(() => null)
  return Promise.all(
    updates.map(async (u): Promise<AnnouncedUpdate> => {
      const stationIds = u.addedStopStationIds ?? []
      if (stationIds.length === 0) return u
      const last = previous.find((p) => p.id === u.id)?.addedStops
      const known = last && sameStations(last.stationIds, stationIds) ? last : undefined
      if (!feed || known?.feedId === feed.feedId) return { ...u, addedStops: known }
      try {
        const found = (await Promise.all(stationIds.map((id) => find(feed.feedId, id, u.windows)))).flat()
        return { ...u, addedStops: { feedId: feed.feedId, stationIds, trains: found.length > 0 ? found : (known?.trains ?? []) } }
      } catch (error) {
        logger.warn(logNames.announcements.addedStopsFailed, { error, update: u.id })
        return { ...u, addedStops: known }
      }
    }),
  )
}

// --- in words ----------------------------------------------------------------------------

/** A station by its name in each language, without the hyphens the catalogue has around some of them. */
const stationName = (id: string): LocalizedText => {
  const station = stationsObject[id]
  const plain = (name: string) =>
    name
      .replace(/\s+[-–]\s+/g, " ")
      .replace(/\s+/g, " ")
      .trim()
  return {
    he: plain(station?.hebrew ?? id),
    en: plain(station?.english ?? id),
    ru: plain(station?.russian ?? id),
    ar: plain(station?.arabic ?? id),
  }
}

/** One train in the timetable's eyes: the thousands digit marks the days on which it runs otherwise, say not as far. */
const isVariant = (a: AddedStop, b: AddedStop): boolean =>
  a.trainNumber % 1000 === b.trainNumber % 1000 &&
  a.stationId === b.stationId &&
  a.time === b.time &&
  a.fromStationId === b.fromStationId

/** The points for the update's details: which train, from where to where, and when it stops; its variants with it. */
export const addedStopTexts = (stops: AddedStop[]): LocalizedText[] => {
  const byNumber = [...stops].sort((a, b) => a.trainNumber - b.trainNumber)
  const main = stops.filter((stop) => byNumber.find((other) => isVariant(stop, other)) === stop)
  return main.map((stop) => {
    const [at, from, to] = [stop.stationId, stop.fromStationId, stop.toStationId].map(stationName)
    const { trainNumber: n, time } = stop
    const variants = byNumber
      .filter((other) => other !== stop && isVariant(stop, other))
      .map((v) => ({ n: v.trainNumber, to: v.toStationId === stop.toStationId ? undefined : stationName(v.toStationId) }))
    const beside = (write: (v: (typeof variants)[number]) => string) => variants.map((v) => ` (${write(v)})`).join("")
    return {
      he: `רכבת ${n} מ${from.he} ל${to.he}${beside((v) => `בחלק מהימים ${v.n}${v.to ? ` ל${v.to.he}` : ""}`)} עוצרת ב${at.he} בשעה ${time}.`,
      en: `Train ${n} from ${from.en} to ${to.en}${beside((v) => `on some days ${v.n}${v.to ? ` to ${v.to.en}` : ""}`)} stops at ${at.en} at ${time}.`,
      ru: `Поезд ${n} ${from.ru} – ${to.ru}${beside((v) => `в некоторые дни ${v.n}${v.to ? ` до станции ${v.to.ru}` : ""}`)} останавливается на станции ${at.ru} в ${time}.`,
      ar: `القطار ${n} من ${from.ar} إلى ${to.ar}${beside((v) => `في بعض الأيام ${v.n}${v.to ? ` إلى ${v.to.ar}` : ""}`)} يتوقف في ${at.ar} الساعة ${time}.`,
    }
  })
}
