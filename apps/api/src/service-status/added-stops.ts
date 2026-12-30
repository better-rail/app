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
  /** When it leaves the station, from its service date's midnight. */
  offsetSec: number
  /** The train's own first and last stations. */
  fromStationId: string
  toStationId: string
  /** The period of the change this goes for: in another one they may be other trains. */
  window: UpdateWindow
}

/** What is known of an update's trains, with the feed and the stations and periods they were last looked for in. */
export type AddedStops = { feedId: string; scope: string; trains: AddedStop[] }

/** A run of a train on one service date. */
export type Run = { trainNumber: number; date: string; tripId: string }
/** A run that calls at the station. */
export type Call = Run & { offsetSec: number }

/** What the timetable has around one station. */
export type StationTimetable = {
  stationId: string
  calls: Call[]
  /** Every run of the trains in question, calling there or not. */
  runs: Run[]
  /** The stations of each run, in order. */
  stops: Map<string, string[]>
}

/** More trains than this is another timetable, not a few stops for an event. */
const MAX_TRAINS = 8

/** Trains that call there during the change only: more than this and the whole timetable is another. */
const MAX_CANDIDATES = 80

const weekday = (date: string): number => new Date(serviceMidnightMs(date)).getUTCDay()

/** By when it calls: a train of the last evening can call after midnight, and be of the next day already. */
const isDuring = (date: string, offsetSec: number, w: UpdateWindow): boolean => {
  const at = serviceMidnightMs(date) + offsetSec * 1000
  return windowStartMs(w) <= at && (w.to === null || at < Date.parse(`${w.to}Z`))
}

export const isSameWindow = (a: UpdateWindow, b: UpdateWindow): boolean => a.from === b.from && a.to === b.to

const isSameStop = (a: AddedStop, b: AddedStop): boolean =>
  a.offsetSec === b.offsetSec && a.fromStationId === b.fromStationId && a.toStationId === b.toStationId

/** The trains that call there during the change, and on no like weekday outside it. */
const candidatesOf = (calls: Call[], windows: UpdateWindow[]): number[] =>
  [...new Set(calls.map((c) => c.trainNumber))].filter((trainNumber) => {
    const own = calls.filter((c) => c.trainNumber === trainNumber)
    const isIn = (c: Call) => windows.some((w) => isDuring(c.date, c.offsetSec, w))
    const weekdays = new Set(own.filter(isIn).map((c) => weekday(c.date)))
    return weekdays.size > 0 && own.every((c) => isIn(c) || !weekdays.has(weekday(c.date)))
  })

/** `run` goes by the station where `calling` stops: from a station that one has before it to one it has after. */
const runsPast = (run: string[], calling: string[], stationId: string): boolean => {
  const at = calling.indexOf(stationId)
  const before = run.findIndex((id) => calling.slice(0, at).includes(id))
  return !run.includes(stationId) && before >= 0 && run.slice(before + 1).some((id) => calling.slice(at + 1).includes(id))
}

/**
 * What a feed says of a train's stop there in one period of the change: "added" when it stops on every date it runs on,
 * always alike, and on a like weekday outside the change runs past; "not" when it does otherwise; "unknown" when the feed
 * has no such days to tell by.
 */
const verdictOn = (
  trainNumber: number,
  { stationId, calls, runs, stops }: StationTimetable,
  window: UpdateWindow,
  windows: UpdateWindow[],
  knownOffsetSec?: number,
): { is: "added" | "not" | "unknown"; stop?: AddedStop } => {
  const own = calls.filter((c) => c.trainNumber === trainNumber)
  const inWindow = own.filter((c) => isDuring(c.date, c.offsetSec, window))
  const offsetSec = inWindow[0]?.offsetSec ?? knownOffsetSec
  if (offsetSec === undefined) return { is: "unknown" }
  const ofTrain = runs.filter((r) => r.trainNumber === trainNumber)
  const during = ofTrain.filter((r) => isDuring(r.date, offsetSec, window))
  if (during.length === 0) return { is: "unknown" }

  const seen = inWindow.map((c): AddedStop => {
    const trip = stops.get(c.tripId) ?? []
    return { trainNumber, stationId, offsetSec: c.offsetSec, fromStationId: trip[0], toStationId: trip[trip.length - 1], window }
  })
  const calling = new Set(own.map((c) => c.tripId + c.date))
  const doesCall = (r: Run) => calling.has(r.tripId + r.date)
  // It may still stop there, moved to an hour the change is not in force
  const callsIn = new Set(inWindow.map((c) => c.tripId + c.date))
  if (!during.every((r) => callsIn.has(r.tripId + r.date)) || !seen.every((s) => isSameStop(s, seen[0]))) return { is: "not" }

  const weekdays = new Set(during.map((r) => weekday(r.date)))
  const outside = ofTrain.filter((r) => weekdays.has(weekday(r.date)) && !windows.some((w) => isDuring(r.date, offsetSec, w)))
  if (outside.some(doesCall)) return { is: "not" }
  const trip = stops.get(inWindow[0].tripId) ?? []
  // One that does not get that far on a holiday, say, tells nothing of the stop
  const isPassed = outside.some((r) => runsPast(stops.get(r.tripId) ?? [], trip, stationId))
  return { is: isPassed ? "added" : "unknown", stop: seen[0] }
}

/** The stops there for the change only, and of those `known` from earlier feeds the ones this one does not disprove. */
export const addedStopsAt = (timetable: StationTimetable, windows: UpdateWindow[], known: AddedStop[] = []): AddedStop[] =>
  windows.flatMap((window) => {
    const knownHere = known.filter((k) => k.stationId === timetable.stationId && isSameWindow(k.window, window))
    const found = candidatesOf(timetable.calls, windows).flatMap((n) => {
      const { is, stop } = verdictOn(n, timetable, window, windows)
      return is === "added" && stop ? [stop] : []
    })
    const kept = knownHere.filter((k) => {
      if (found.some((f) => f.trainNumber === k.trainNumber)) return false
      const { is, stop } = verdictOn(k.trainNumber, timetable, window, windows, k.offsetSec)
      return is === "unknown" && (!stop || isSameStop(stop, k))
    })
    const all = found.length > MAX_TRAINS ? kept : [...found, ...kept]
    return all.sort((a, b) => nightOrder(a) - nightOrder(b))
  })

/** From four in the morning on, so that a train after midnight comes after those of the evening. */
const nightOrder = ({ offsetSec }: AddedStop) => (offsetSec - 4 * 3600 + SECONDS_PER_DAY) % SECONDS_PER_DAY

const findAt = async (feedId: string, stationId: string, windows: UpdateWindow[], known: AddedStop[]): Promise<AddedStop[]> => {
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
  const numbers = [
    ...new Set([
      ...(candidates.length > MAX_CANDIDATES ? [] : candidates),
      ...known.filter((k) => k.stationId === stationId).map((k) => k.trainNumber),
    ]),
  ]
  if (numbers.length === 0) return []
  const among = `t.feed_id = ? AND t.train_number IN (${numbers.map(() => "?").join(", ")})`
  const { rows: runs } = await query<Run>(
    `SELECT t.train_number AS trainNumber, cd.service_date AS date, t.trip_id AS tripId
       FROM trips t
       JOIN calendar_dates cd ON cd.feed_id = t.feed_id AND cd.service_id = t.service_id
      WHERE ${among}`,
    [feedId, ...numbers],
  )
  // From the trips to their stops, by the key of both: the other way round, or with rail_id asked for, it reads the feed whole
  const { rows: stopRows } = await query<{ tripId: string; railId: number | null }>(
    `SELECT st.trip_id AS tripId, st.rail_id AS railId
       FROM trips t
      CROSS JOIN stop_times st
      WHERE st.feed_id = t.feed_id AND st.trip_id = t.trip_id AND ${among}
      ORDER BY st.trip_id, st.stop_sequence`,
    [feedId, ...numbers],
  )
  const stops = new Map<string, string[]>()
  for (const { tripId, railId } of stopRows)
    if (railId !== null) stops.set(tripId, [...(stops.get(tripId) ?? []), String(railId)])
  const asked = calls.filter((c) => numbers.includes(c.trainNumber))
  return addedStopsAt({ stationId, calls: asked, runs, stops }, windows, known)
}

/**
 * The updates with the trains behind their added stops, as far as the timetable tells. What `previous` found for the same
 * station and period stays until a newer feed disproves it. A failure costs the trains only.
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
      const scope = JSON.stringify([[...stationIds].sort(), u.windows])
      const last = previous.find((p) => p.id === u.id)?.addedStops
      const known = (last?.trains ?? []).filter(
        (t) => stationIds.includes(t.stationId) && u.windows.some((w) => isSameWindow(w, t.window)),
      )
      const asKnown = { ...u, addedStops: last && { ...last, trains: known } }
      if (!feed || (last?.feedId === feed.feedId && last.scope === scope)) return asKnown
      try {
        const trains = (await Promise.all(stationIds.map((id) => find(feed.feedId, id, u.windows, known)))).flat()
        return { ...u, addedStops: { feedId: feed.feedId, scope, trains } }
      } catch (error) {
        logger.warn(logNames.announcements.addedStopsFailed, { error, update: u.id })
        return asKnown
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
  a.offsetSec % SECONDS_PER_DAY === b.offsetSec % SECONDS_PER_DAY &&
  a.fromStationId === b.fromStationId

/** The points for the update's details: which train, from where to where, and when it stops; its variants with it. */
export const addedStopTexts = (stops: AddedStop[]): LocalizedText[] => {
  const byNumber = [...stops].sort((a, b) => a.trainNumber - b.trainNumber)
  const main = stops.filter((stop) => byNumber.find((other) => isVariant(stop, other)) === stop)
  return main.map((stop) => {
    const [at, from, to] = [stop.stationId, stop.fromStationId, stop.toStationId].map(stationName)
    const n = stop.trainNumber
    const time = formatOffset(stop.offsetSec % SECONDS_PER_DAY).slice(0, 5)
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
