/**
 * timetable.ts — Israel Railways' own timetable compared with the GTFS schedule.
 *
 * Israel Railways does not announce every cancellation, and the SIRI feed only
 * sees a train once it reports. Their timetable search, though, always reflects
 * what they mean to run: a cancelled train drops out of it, a train ending short
 * loses its last stops, an extra train for a concert appears in it. So every few
 * minutes the trains due in the next couple of hours are looked up there and set
 * against the schedule.
 *
 * With the fewest requests: one search between two stations returns every train
 * of the whole day that calls at both, in that order, with each train's full
 * route — so a greedy cover over station pairs (a dozen or so, mostly adjacent
 * hub stations like Savidor → HaShalom) sees every scheduled train at once.
 * Trains are matched by number and departure time across the neighbouring
 * service dates, because the search files a train under the calendar day it
 * leaves the first station of the pair, while the schedule files it under its
 * service date.
 *
 * The pure parts (`coverTrips`, `compareLeg`, `checkResponse`) are tested
 * without a database or the API (tests/timetable-check.test.ts).
 */
import { config } from "../config"
import { getActiveFeed } from "../db"
import { logNames, logger } from "../logs"
import { type DayTrips, type StopNode, type TripData, loadDayTrips, serviceDateOf } from "../requests/gtfs-route-api"
import { searchTimetableOnRailApi } from "../requests/rail-api"
import { LanguageCode, railApiLocales } from "../locales/i18n"
import { naiveNowMs } from "../siri/correlate"
import type { RailApiGetRoutesResult, Train } from "../types/rail-response"
import { addDays, toIsoString } from "../utils/gtfs-time"

// --- what the check publishes ----------------------------------------------------------

/** What Israel Railways' timetable says about one scheduled train, when it differs from the schedule. */
export type TripCheck = {
  /** The train is not in Israel Railways' timetable any more. */
  cancelled?: true
  /** Scheduled stops (rail ids) the train no longer calls at, in trip order. */
  skipped?: number[]
  /** The train now ends here (rail id) instead of its scheduled destination. */
  curtailedTo?: number
  /** When the train leaves the first station it still calls at, when that isn't its origin (naive epoch ms). */
  startTs?: number
  /** Israel Railways' own delay estimate (minutes), for the record; delays come from SIRI. */
  delayMin?: number
  /** The extra train that takes over the stops this one no longer makes, or some of them. */
  replacement?: ExtraTrain
}

/** A train Israel Railways runs that the schedule does not know. */
export type ExtraTrain = {
  trainNumber: number
  /** The calendar date it leaves its origin. */
  serviceDate: string
  stops: StopNode[]
}

export type TimetableCheck = {
  /** Real epoch ms of the check (staleness). */
  updatedAt: number
  feedId: string
  /** Naive wall-clock ISO bounds of the scheduled departures looked at. */
  window: { from: string; to: string }
  /** How many searches the cover took, and how many of them answered and were trusted. */
  requests: number
  trusted: number
  /** Scheduled trains looked at, and how many the timetable confirmed. */
  scheduled: number
  confirmed: number
  /** Keyed by the schedule's trip key; only trains that differ from it. */
  trains: Record<string, TripCheck>
  /** Trip keys of the trains whose search failed or wasn't trusted: the check says nothing about them. */
  unchecked: string[]
  extras: ExtraTrain[]
  /** Itinerary notices the timetable attached, deduplicated, for the debug route. */
  messages: { trainNumbers: string; title: string; message: string; severity: number }[]
}

/** One car, as Israel Railways lists it. */
export type TrainCar = {
  id: number
  /** Its place in the train as given: a hauled train's often start at 2. */
  position: number
  type: string | null
  model: string | null
  accessible: boolean
  bicycle: boolean
}

export type TrainCars = {
  /** The first car's type, which is the train's (DD, EMU). */
  type: string | null
  count: number
  seats: number | null
  cars: TrainCar[]
}

/** One train on one service day. An extra train may share its number with a scheduled one. */
export const trainKey = (train: { serviceDate: string; trainNumber: number; extra: boolean }): string =>
  `${train.serviceDate}#${train.trainNumber}${train.extra ? "#extra" : ""}`

/** What Israel Railways lists about one train, whether or not it differs from the schedule. */
export type TrainDetails = {
  /** Undefined while its cars aren't listed. */
  cars?: TrainCars
  /** By rail id, where one is given. */
  platforms: Record<number, number>
  /** Extra trains only, the live feed having the others: the delay (minutes) last predicted at each station, by rail id. */
  delays?: Record<number, number>
}

/** What the check saw beyond its findings. Only the history wants it, so it is kept apart from the check the API reads. */
export type TimetableDetails = {
  /** The check's own. */
  updatedAt: number
  /** By `trainKey`. */
  trains: Record<string, TrainDetails>
  /** The extra trains until they arrive; the check's own list drops them half an hour into the run. */
  extras: ExtraTrain[]
}

const trainPlatforms = (leg: Train): Record<number, number> => {
  const platforms: Record<number, number> = {}
  for (const { stationId, platform } of leg.routeStations ?? []) {
    if (Number(platform) > 0) platforms[Number(stationId)] = Number(platform)
  }
  return platforms
}

const trainDelays = (leg: Train): Record<number, number> => {
  const delays: Record<number, number> = {}
  for (const entry of leg.etaDiffTimes ?? []) {
    if (typeof entry?.difMin === "number" && Number.isFinite(entry.difMin)) delays[entry.stationId] = Math.round(entry.difMin)
  }
  return delays
}

/**
 * `next` with the delays `previous` had: Israel Railways lists them for the next few stations only, so what was
 * last predicted for the stations behind the train is in the checks before.
 */
export const carryDelays = (previous: TimetableDetails | null, next: TimetableDetails): TimetableDetails => ({
  ...next,
  trains: Object.fromEntries(
    Object.entries(next.trains).map(([key, train]) => [
      key,
      train.delays ? { ...train, delays: { ...previous?.trains[key]?.delays, ...train.delays } } : train,
    ]),
  ),
})

/** A train's cars, front first; undefined while Israel Railways doesn't list them. */
export const trainCars = (leg: Train): TrainCars | undefined => {
  const data = leg.visaWagonData
  if (!data?.wagons?.length) return undefined
  const cars = data.wagons
    .map((wagon) => ({
      id: wagon.krsid,
      position: wagon.shurA2,
      type: wagon.krsG3 || null,
      model: wagon.kvsgkr || null,
      accessible: wagon.handicapped === true,
      bicycle: wagon.bicycle === true,
    }))
    .sort((a, b) => a.position - b.position)
  return { type: cars[0].type, count: data.totkr || cars.length, seats: data.seatplaces || null, cars }
}

// --- the cover -------------------------------------------------------------------------

export type Pair = { from: number; to: number }

const pairKey = (p: Pair) => `${p.from}-${p.to}`

const groupByTrainNumber = <T>(items: T[], numberOf: (item: T) => number): Map<number, T[]> => {
  const groups = new Map<number, T[]>()
  for (const item of items) {
    const list = groups.get(numberOf(item)) ?? []
    list.push(item)
    groups.set(numberOf(item), list)
  }
  return groups
}

/** Where a trip calls at `from` and later at `to`; the index of the `from` stop, or -1. */
const stopIndexOfPair = (trip: TripData, pair: Pair): number => {
  const i = trip.stops.findIndex((s) => s.railId === pair.from)
  if (i < 0) return -1
  return trip.stops.slice(i + 1).some((s) => s.railId === pair.to) ? i : -1
}

/**
 * The fewest station pairs whose searches see every given trip: a greedy set cover over
 * every ordered pair of stops any trip makes, largest coverage first.
 */
export const coverTrips = (trips: TripData[]): { pair: Pair; trips: TripData[] }[] => {
  const covers = new Map<string, { pair: Pair; trips: TripData[] }>()
  for (const trip of trips) {
    for (let x = 0; x < trip.stops.length; x++) {
      for (let y = x + 1; y < trip.stops.length; y++) {
        const pair = { from: trip.stops[x].railId, to: trip.stops[y].railId }
        const key = pairKey(pair)
        const entry = covers.get(key) ?? { pair, trips: [] }
        if (!entry.trips.includes(trip)) entry.trips.push(trip)
        covers.set(key, entry)
      }
    }
  }

  const left = new Set(trips)
  const chosen: { pair: Pair; trips: TripData[] }[] = []
  while (left.size > 0) {
    let best: { pair: Pair; trips: TripData[] } | undefined
    let bestCount = 0
    for (const entry of covers.values()) {
      const count = entry.trips.reduce((n, t) => n + (left.has(t) ? 1 : 0), 0)
      if (count > bestCount) {
        best = entry
        bestCount = count
      }
    }
    if (!best) break
    const covered = best.trips.filter((t) => left.has(t))
    for (const t of covered) left.delete(t)
    chosen.push({ pair: best.pair, trips: covered })
  }
  return chosen
}

// --- the comparison --------------------------------------------------------------------

/** A train's departure is matched to the schedule within this. */
const MATCH_TOLERANCE_MS = 15 * 60_000
/** A search missing more than this share of its expected trains is a schedule mismatch, not cancellations. */
const DISTRUST_MISSING_SHARE = 0.3
const DISTRUST_MIN_EXPECTED = 5
const DAY_MS = 24 * 60 * 60_000

const naiveMs = (iso: string): number => Date.parse(`${iso}Z`)

/** The train's stops from the search's route (station ids and "HH:MM" arrivals) as schedule-style stops. */
export const legStops = (leg: Train, serviceDate: string): StopNode[] => {
  const stops: StopNode[] = []
  let day = serviceDate
  let previous = -1
  for (const station of leg.routeStations ?? []) {
    const [h, m] = String(station.arrivalTime).split(":").map(Number)
    if (!Number.isFinite(h) || !Number.isFinite(m)) continue
    const minutes = h * 60 + m
    // Times wrap past midnight along the run.
    if (minutes < previous - 12 * 60) day = addDays(day, 1)
    previous = minutes
    const ts = naiveMs(`${day}T${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:00`)
    stops.push({ railId: Number(station.stationId), platform: Number(station.platform) || 0, arrTs: ts, depTs: ts })
  }
  return stops
}

/**
 * What the timetable's version of a scheduled train says differs: stops it no longer
 * calls at, or an earlier end. A route the schedule does not know (stations the
 * schedule lacks) is a schedule mismatch and yields nothing.
 */
export const compareLeg = (trip: TripData, leg: Train): TripCheck | undefined => {
  const route = (leg.routeStations ?? []).map((s) => Number(s.stationId))
  if (route.length < 2) return undefined
  const scheduled = trip.stops.map((s) => s.railId)
  if (route.some((id) => !scheduled.includes(id))) return undefined

  const check: TripCheck = {}
  const delay = Number(leg.trainPosition?.calcDiffMinutes)
  if (Number.isFinite(delay) && delay > 0) check.delayMin = Math.round(delay)

  const last = route[route.length - 1]
  const lastAt = scheduled.indexOf(last)
  if (last !== scheduled[scheduled.length - 1] && lastAt > 0) check.curtailedTo = last

  const served = new Set(route)
  const end = check.curtailedTo !== undefined ? lastAt : scheduled.length - 1
  const skipped = scheduled.slice(0, end + 1).filter((id) => !served.has(id))
  if (skipped.length > 0) check.skipped = skipped
  // Such a train is often given new times too, and riders must not come by the old ones
  if (skipped[0] === scheduled[0]) {
    const start = legStops(leg, trip.tripKey.slice(0, 10)).find((s) => s.railId === route[0])
    const planned = trip.stops.find((s) => s.railId === route[0])
    // The route has clock times only: on the day closest to the schedule's
    if (start && planned) check.startTs = start.depTs - Math.round((start.depTs - planned.depTs) / DAY_MS) * DAY_MS
  }

  return Object.keys(check).length > 0 ? check : undefined
}

/** The scheduled stops (rail ids) a train no longer makes, by what the check found, in trip order. */
export const lostStops = (trip: TripData, check: { cancelled?: boolean; skipped?: number[]; curtailedTo?: number }): number[] => {
  const ids = trip.stops.map((s) => s.railId)
  if (check.cancelled) return ids
  const end = check.curtailedTo === undefined ? -1 : ids.indexOf(check.curtailedTo)
  return ids.filter((id, at) => check.skipped?.includes(id) || (end >= 0 && at > end))
}

/**
 * Whether the check looked the train up, so that not differing from the schedule means it runs. `startTs` is when it
 * leaves the first station it still calls at. A late train is followed for longer than it is checked.
 */
export const wasLookedUp = (check: TimetableCheck, trip: TripData, startTs = trip.stops[0].depTs): boolean =>
  !check.unchecked.includes(trip.tripKey) &&
  toIsoString(trip.stops[trip.stops.length - 1].arrTs) >= check.window.from &&
  toIsoString(startTs) <= check.window.to

/** A replacement keeps to the times of the train it stands in for within this. */
const REPLACEMENT_TOLERANCE_MS = 10 * 60_000

/**
 * The extra train run in place of the stops a train no longer makes: it carries the same number under another
 * thousands digit (8121 for 121), and calls at two or more of those stops at about the same times. The number alone
 * is no evidence, for some four-digit trains only share it.
 */
export const replacementFor = (trip: TripData, check: TripCheck, extras: ExtraTrain[]): ExtraTrain | undefined => {
  const lost = new Set(lostStops(trip, check))
  if (lost.size === 0) return undefined
  const scheduledAt = new Map(trip.stops.map((s) => [s.railId, s.depTs]))
  return extras.find((extra) => {
    if (extra.trainNumber < 1000 || extra.trainNumber === trip.trainNumber) return false
    if (extra.trainNumber % 1000 !== trip.trainNumber % 1000) return false
    const shared = extra.stops.filter((s) => scheduledAt.has(s.railId))
    return (
      shared.filter((s) => lost.has(s.railId)).length >= 2 &&
      shared.every((s) => Math.abs(s.depTs - scheduledAt.get(s.railId)!) <= REPLACEMENT_TOLERANCE_MS)
    )
  })
}

export type ResponseCheck = {
  trusted: boolean
  /** Keyed by trip key. */
  trains: Record<string, TripCheck>
  extras: ExtraTrain[]
  /** By `trainKey`, the running extras included. */
  details: Record<string, TrainDetails>
  /** Extra trains that have not arrived by the start of the window, `extras` among them. */
  runningExtras: ExtraTrain[]
  confirmed: number
}

/**
 * One search's answer against the trips it was expected to show. A trip with no train of
 * its number leaving the pair's first station near its scheduled time is cancelled; a
 * train of a number the schedule has no trip for near that time is extra. When too many
 * trips are missing the schedule is what is wrong (a feed lagging Israel Railways' changes)
 * and nothing is concluded from that search.
 */
export const checkResponse = (
  pair: Pair,
  serviceDate: string,
  expected: TripData[],
  allTrips: TripData[],
  response: RailApiGetRoutesResult,
  /** Naive epoch bounds on departures from the pair's first station for a train to count as extra. */
  window?: { from: number; to: number },
): ResponseCheck => {
  const legs = (response.result?.travels ?? []).flatMap((t) => t.trains ?? [])
  const byNumber = groupByTrainNumber(legs, (leg) => Number(leg.trainNumber))
  const scheduledByNumber = groupByTrainNumber(allTrips, (trip) => trip.trainNumber)

  const departures = new Map(legs.map((leg) => [leg, naiveMs(String(leg.departureTime).slice(0, 19))]))
  const legDeparture = (leg: Train): number => departures.get(leg) ?? naiveMs(String(leg.departureTime).slice(0, 19))
  // A leg leaves from its own origin — the pair's first station for a direct train, but the search
  // also lists legs of connecting itineraries from elsewhere — so the schedule is read at that station.
  const departsLike = (trip: TripData, leg: Train): boolean => {
    const stop = trip.stops.find((s) => s.railId === Number(leg.orignStation))
    return stop !== undefined && Math.abs(legDeparture(leg) - stop.depTs) <= MATCH_TOLERANCE_MS
  }
  const matchedLegs = new Set<Train>()
  const trains: Record<string, TripCheck> = {}
  const details: Record<string, TrainDetails> = {}
  let confirmed = 0
  let missing = 0

  for (const trip of expected) {
    if (stopIndexOfPair(trip, pair) < 0) continue
    const leg = (byNumber.get(trip.trainNumber) ?? []).find((l) => !matchedLegs.has(l) && departsLike(trip, l))
    if (!leg) {
      missing += 1
      trains[trip.tripKey] = { cancelled: true }
      continue
    }
    matchedLegs.add(leg)
    confirmed += 1
    details[trainKey({ serviceDate: serviceDateOf(trip), trainNumber: trip.trainNumber, extra: false })] = {
      cars: trainCars(leg),
      platforms: trainPlatforms(leg),
    }
    const diff = compareLeg(trip, leg)
    if (diff) trains[trip.tripKey] = diff
  }

  const trusted = !(missing >= DISTRUST_MIN_EXPECTED && missing / Math.max(1, expected.length) > DISTRUST_MISSING_SHARE)
  if (!trusted) return { trusted, trains: {}, extras: [], details: {}, runningExtras: [], confirmed }

  // Trains the schedule has no trip for: by number near the departure, over every loaded date.
  const extras: ExtraTrain[] = []
  const runningExtras: ExtraTrain[] = []
  const seen = new Set<number>()
  for (const leg of legs) {
    if (matchedLegs.has(leg) || seen.has(Number(leg.trainNumber))) continue
    const dep = legDeparture(leg)
    if (window && dep > window.to) continue
    if ((scheduledByNumber.get(Number(leg.trainNumber)) ?? []).some((t) => departsLike(t, leg))) continue
    const stops = legStops(leg, serviceDate)
    if (stops.length < 2 || (window && stops[stops.length - 1].arrTs < window.from)) continue
    seen.add(Number(leg.trainNumber))
    const extra = { trainNumber: Number(leg.trainNumber), serviceDate: toIsoString(stops[0].depTs).slice(0, 10), stops }
    runningExtras.push(extra)
    if (!window || dep >= window.from) extras.push(extra)
    details[trainKey({ ...extra, extra: true })] = {
      cars: trainCars(leg),
      platforms: trainPlatforms(leg),
      delays: trainDelays(leg),
    }
  }

  return { trusted, trains, extras, details, runningExtras, confirmed }
}

// --- one check --------------------------------------------------------------------------

export type CheckDeps = {
  search: (pair: Pair, date: string, hour: string) => Promise<RailApiGetRoutesResult>
  loadTrips: (feedId: string, date: string) => Promise<DayTrips>
  feedId: () => Promise<string | null>
  nowNaiveMs: () => number
  nowRealMs: () => number
  /** Publish the check and its details (the gatherer's storage). */
  write: (check: TimetableCheck, details: TimetableDetails) => Promise<void>
}

const defaultDeps: Omit<CheckDeps, "write"> = {
  search: (pair, date, hour) =>
    searchTimetableOnRailApi({
      fromStation: pair.from,
      toStation: pair.to,
      date,
      hour,
      scheduleType: "ByDeparture",
      languageId: railApiLocales[LanguageCode.he],
    }),
  loadTrips: loadDayTrips,
  feedId: async () => (await getActiveFeed())?.feedId ?? null,
  nowNaiveMs: naiveNowMs,
  nowRealMs: Date.now,
}

/**
 * A train missing from the search that covers it may still run part of its route, out of that search's sight: 121
 * ending in Haifa is in no search from Tel Aviv. So it is looked up again at either end of its route, and is cancelled
 * only when it is at neither. "unknown" when a search failed, or when the train runs a route the schedule doesn't know.
 */
const checkMissingTrain = async (
  trip: TripData,
  search: (pair: Pair, date: string, hour: string) => Promise<RailApiGetRoutesResult>,
): Promise<TripCheck | "unknown"> => {
  const { stops } = trip
  const ends = [
    [stops[0], stops[1]],
    [stops[stops.length - 2], stops[stops.length - 1]],
  ]
  for (const [from, to] of ends) {
    const departure = toIsoString(from.depTs)
    let response: RailApiGetRoutesResult
    try {
      response = await search({ from: from.railId, to: to.railId }, departure.slice(0, 10), departure.slice(11, 16))
    } catch {
      return "unknown"
    }
    const leg = (response.result?.travels ?? [])
      .flatMap((t) => t.trains ?? [])
      .find(
        (l) =>
          Number(l.trainNumber) === trip.trainNumber &&
          Number(l.orignStation) === from.railId &&
          Math.abs(naiveMs(String(l.departureTime).slice(0, 19)) - from.depTs) <= MATCH_TOLERANCE_MS,
      )
    if (leg) return compareLeg(trip, leg) ?? "unknown"
  }
  return { cancelled: true }
}

/** Trains still running, or leaving within the window. */
const WINDOW_BEHIND_MS = 30 * 60_000

/**
 * Look every train due in the window up in Israel Railways' timetable, with as few searches
 * as cover them, and publish what differs from the schedule.
 */
export const runTimetableCheck = async (
  overrides: Pick<CheckDeps, "write"> & Partial<CheckDeps>,
): Promise<TimetableCheck | null> => {
  const deps = { ...defaultDeps, ...overrides }
  const feedId = await deps.feedId()
  if (!feedId) return null

  const nowNaive = deps.nowNaiveMs()
  const today = toIsoString(nowNaive).slice(0, 10)
  const dates = [addDays(today, -1), today, addDays(today, 1)]
  const days = await Promise.all(dates.map((date) => deps.loadTrips(feedId, date)))
  const allTrips = days.flatMap((day) => [...day.values()]).filter((t) => t.stops.length >= 2)

  const windowFrom = nowNaive - WINDOW_BEHIND_MS
  const windowTo = nowNaive + config.timetableWindowMinutes * 60_000
  const due = allTrips.filter((t) => {
    const start = t.stops[0].depTs
    const end = t.stops[t.stops.length - 1].arrTs
    return start <= windowTo && end >= windowFrom
  })

  // Each search is filed under the calendar day the train leaves the pair's first station,
  // so a pair straddling midnight takes a search per day.
  const searches: { pair: Pair; date: string; hour: string; trips: TripData[] }[] = []
  for (const { pair, trips } of coverTrips(due)) {
    const byDate = new Map<string, { trips: TripData[]; earliest: number }>()
    for (const trip of trips) {
      const depTs = trip.stops[stopIndexOfPair(trip, pair)].depTs
      const date = toIsoString(depTs).slice(0, 10)
      const dated = byDate.get(date) ?? { trips: [], earliest: depTs }
      dated.trips.push(trip)
      dated.earliest = Math.min(dated.earliest, depTs)
      byDate.set(date, dated)
    }
    for (const [date, dated] of byDate) {
      searches.push({ pair, date, hour: toIsoString(dated.earliest).slice(11, 16), trips: dated.trips })
    }
  }

  const check: TimetableCheck = {
    updatedAt: deps.nowRealMs(),
    feedId,
    window: { from: toIsoString(windowFrom), to: toIsoString(windowTo) },
    requests: searches.length,
    trusted: 0,
    scheduled: due.length,
    confirmed: 0,
    trains: {},
    unchecked: [],
    extras: [],
    messages: [],
  }
  const seenMessages = new Set<string>()
  const seenExtras = new Set<string>()
  const seenRunningExtras = new Set<string>()
  const details: TimetableDetails = { updatedAt: check.updatedAt, trains: {}, extras: [] }

  // Trains missing from one search often start or end at the same stations: each pair is asked about once.
  const lookUps = new Map<string, Promise<RailApiGetRoutesResult>>()
  const lookUp = (pair: Pair, date: string, hour: string) => {
    const key = `${pairKey(pair)}|${date}`
    const known = lookUps.get(key)
    if (known) return known
    check.requests += 1
    const response = deps.search(pair, date, hour)
    lookUps.set(key, response)
    response.catch((error) => logger.warn(logNames.timetableCheck.requestFailed, { pair: pairKey(pair), date, error }))
    return response
  }

  for (const search of searches) {
    let response: RailApiGetRoutesResult
    try {
      response = await deps.search(search.pair, search.date, search.hour)
    } catch (error) {
      logger.warn(logNames.timetableCheck.requestFailed, { pair: pairKey(search.pair), date: search.date, error })
      check.unchecked.push(...search.trips.map((t) => t.tripKey))
      continue
    }
    const result = checkResponse(search.pair, search.date, search.trips, allTrips, response, { from: windowFrom, to: windowTo })
    check.confirmed += result.confirmed
    if (!result.trusted) {
      logger.warn(logNames.timetableCheck.distrusted, {
        pair: pairKey(search.pair),
        date: search.date,
        expected: search.trips.length,
        confirmed: result.confirmed,
      })
      check.unchecked.push(...search.trips.map((t) => t.tripKey))
      continue
    }
    check.trusted += 1
    for (const trip of search.trips) {
      if (!result.trains[trip.tripKey]?.cancelled) continue
      const found = await checkMissingTrain(trip, lookUp)
      if (found === "unknown") {
        delete result.trains[trip.tripKey]
        check.unchecked.push(trip.tripKey)
      } else {
        result.trains[trip.tripKey] = found
        if (!found.cancelled) check.confirmed += 1
      }
    }
    Object.assign(check.trains, result.trains)
    Object.assign(details.trains, result.details)
    for (const extra of result.runningExtras) {
      const key = trainKey({ ...extra, extra: true })
      if (seenRunningExtras.has(key)) continue
      seenRunningExtras.add(key)
      details.extras.push(extra)
    }
    for (const extra of result.extras) {
      const key = `${extra.serviceDate}#${extra.trainNumber}`
      if (seenExtras.has(key)) continue
      seenExtras.add(key)
      check.extras.push(extra)
    }
    for (const travel of response.result?.travels ?? []) {
      for (const m of travel.travelMessages ?? []) {
        const key = `${m?.title}|${m?.message}`
        if (seenMessages.has(key)) continue
        seenMessages.add(key)
        check.messages.push({
          trainNumbers: String(m?.trainNumber ?? ""),
          title: String(m?.title ?? ""),
          message: String(m?.message ?? ""),
          severity: Number(m?.sevirity ?? m?.severity ?? 0),
        })
      }
    }
  }

  // By every extra train still on its way: the check's own list drops one half an hour after it leaves.
  for (const trip of due) {
    const found = check.trains[trip.tripKey]
    const replacement = found && replacementFor(trip, found, details.extras)
    if (replacement) found.replacement = replacement
  }

  await deps.write(check, details)
  logger.info(logNames.timetableCheck.checked, {
    requests: check.requests,
    trusted: check.trusted,
    scheduled: check.scheduled,
    confirmed: check.confirmed,
    cancelled: Object.values(check.trains).filter((t) => t.cancelled).length,
    changed: Object.values(check.trains).filter((t) => !t.cancelled).length,
    extras: check.extras.length,
    unchecked: check.unchecked.length,
    withCars: Object.values(details.trains).filter((t) => t.cars).length,
  })
  return check
}

/**
 * The check when it can be relied on: recent, and with at least one search answered when there was
 * anything to search (a check whose every search failed is no evidence that the trains run).
 */
export const usableTimetableCheck = (check: TimetableCheck | null, nowRealMs: number): TimetableCheck | null => {
  if (!check || nowRealMs - check.updatedAt > config.timetableStaleSeconds * 1000) return null
  return check.requests === 0 || check.trusted > 0 ? check : null
}
