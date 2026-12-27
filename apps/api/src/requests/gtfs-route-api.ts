/**
 * gtfs-route-api.ts — GTFS-backed rail timetable search.
 *
 * Given origin/destination 3700-style station IDs and a datetime, it plans
 * upcoming itineraries (direct + transfers) over the rail schedule in D1
 * and returns them in the `RailApiGetRoutesResult` shape the clients expect.
 *
 * Ported from the Bun server unchanged except for where the schedule and the live
 * data come from: the trips are read from D1 and the SIRI snapshot from the poller
 * Durable Object (both behind the same per-isolate caches as before).
 *
 * Planning is a marked-station RAPTOR seeded per candidate first-train, which
 * lists trains by departure (the app's UX) while completing each with the
 * earliest-arrival onward journey of at most three transfers. The network is tiny
 * (~70 stations), so a day's trips are cached in-process and searched over a
 * per-station index; the plan itself is kept per (feed, day, request) and only
 * the real-time overlay is redone on each request.
 *
 * Real-time data (delays into trainPosition.calcDiffMinutes, live platform
 * overrides) comes from the SIRI-SM snapshot the poller Durable Object publishes
 * (see src/siri/) — when no fresh snapshot exists the response is pure schedule
 * (delay 0), which clients already treat as on-time.
 */
import stationsGeo from "../data/rail-stations-geo.json"
import { getActiveFeed, query } from "../db"
import { logNames, logger } from "../logs"
import { getRealtimeSnapshot, makeRealtimeLookup, zeroRealtimeLookup } from "../siri/snapshot"
import type { RealtimeLookup } from "../siri/types"
import { RailApiGetRoutesResult, Train, StopStation, RouteStation } from "../types/rail-response"
import { readShared, writeShared } from "../utils/edge-cache"
import { addDays, parseOffsetSec, railServiceDatesForQuery, toEpochMs, toIsoString } from "../utils/gtfs-time"

// Transfer windows, in real platform-to-platform terms: from the time the rider
// is off one train to the time the next one is on the board, both read the way
// the response displays them.
//
// Five minutes is the floor, and there is no tier beneath it. A change the rider
// cannot make is not a faster journey, it is a missed train and an hour on a
// platform: Kfar Sava-Nordau -> Yokne'am runs twice an evening, and offering the
// later one on three minutes hands someone a connection nobody catches.
const MIN_CONNECTION_MS = 5 * 60 * 1000

// Four when the rider does not have to cross: no bridge, no stairs, no reading
// the boards again. Only when both platforms are known — an unknown one is stored
// as 0, and two of those are not a match.
//
// Savidor's platforms come in island pairs, 1-2, 3-4 and 5-6, each pair sharing
// one face. Stepping over the island is as quick as staying put, so the two
// halves of a pair count as the same platform there.
const MIN_CONNECTION_SAME_PLATFORM_MS = 4 * 60 * 1000
const sameIsland = (a: number, b: number): boolean => Math.ceil(a / 2) === Math.ceil(b / 2)
const onTheSameFace = (railId: number, offPlatform: number, onPlatform: number): boolean =>
  offPlatform > 0 &&
  onPlatform > 0 &&
  (offPlatform === onPlatform || (railId === SAVIDOR_STATION && sameIsland(offPlatform, onPlatform)))
const stayingPut = (off: StopNode, on: StopNode): boolean => onTheSameFace(off.railId, off.platform, on.platform)

// The ceiling on a single wait. Long layovers are self-limiting: the timetable
// only makes one worth taking where nothing shorter connects at all.
const MAX_CONNECTION_MS = 70 * 60 * 1000

/**
 * What counts as a usable change. One standard, not a preference: a floor the
 * rider can actually walk, four minutes where they need not cross and five where
 * they do. There is no faster tier to fall back on, because a change that cannot
 * be made buys nothing at all.
 *
 * The ceiling is a single value too. Treating a roomier one as a fallback only
 * made journeys slower for no gain.
 */
type ConnectionLimits = {
  minAt: (railId: number, onTheSameFace: boolean) => number
  maxMs: number
}
const CONNECTION_LIMITS: ConnectionLimits = {
  minAt: (_railId, onTheSameFace) => (onTheSameFace ? MIN_CONNECTION_SAME_PLATFORM_MS : MIN_CONNECTION_MS),
  maxMs: MAX_CONNECTION_MS,
}
// How much sooner another journey has to get there before this one is giving up
// real time for nothing. Under five minutes is left alone: setting out a little
// earlier to arrive a little later is a trade some riders make, and both options
// are worth listing. At five and above it stops being a trade — Ra'anana West ->
// Lod at 06:08 changing at HaHagana, against the 06:20 that changes at Herzliya
// and still gets in eight minutes sooner.
const CLEARLY_BETTER_MS = 5 * 60 * 1000
// How much of a rider's day another journey has to save before this one stops
// being a choice. Counts both ends of it: the extra wait at the origin and the
// later arrival. Waiting 27 minutes to get in 4 minutes sooner is 31 minutes
// spent on nothing, whereas two minutes for two minutes is a real preference —
// there are reasons to take a train beyond when it lands, a quieter one among
// them.
const WASTED_TIME_MS = 10 * 60 * 1000
// A journey that goes outside the corridor between the two ends has to justify
// itself harder, because the detour is the whole of what it costs you. Tel Aviv
// HaHagana to Kfar Habad by way of Lod-Gane Aviv rides eight minutes past the
// stop to come back for one minute of arrival, and goes. Lod to Yavne West by way
// of Ashdod also leaves the corridor, but costs two minutes — and a quieter train
// is a reason to take it, so it stays.
const DETOUR_WASTED_TIME_MS = 5 * 60 * 1000
// How far apart two departures can be and still be one departure to a rider
// planning the trip. Within it a journey is also measured against what leaves
// just before it (see nearMissed).
const SAME_DEPARTURE_MS = 5 * 60 * 1000
// How far off the direct line a change has to sit before the journey is going the
// wrong way rather than taking a different way. Measured as an angle at the end it
// doubles back over, which makes it a question of direction alone: whether the
// first train carries the rider back the way they came, or past where they were
// going. Distance cannot answer that on its own, because how far a change sits
// from the destination says nothing about which way the rider had to travel to
// reach it. Going by way of a hub is not this, at any distance — Lod to Ashdod
// through Tel Aviv HaHagana turns 96 degrees, and people make that trip on
// purpose; riding north out of Atlit for a train to Tel Aviv turns 177.
const WRONG_WAY_DEGREES = 150
// An itinerary this much longer than the best way to make the same trip has
// stopped being a slower option and become a wrong answer: riding one stop up the
// line to sit 34 minutes and catch the train that would have collected you anyway,
// or waiting an hour to arrive an hour later than the direct service. Both a
// multiple and a margin, so that short hops aren't judged by ratio alone — but the
// margin has to be small, because on a short hop even five times as long is only
// twenty minutes: Tel Aviv HaHagana -> Holon Junction is five minutes direct and
// twenty-six via Rishon LeTsiyon. The ratio is what protects a genuinely
// roundabout route that is still in proportion.
const ABSURDLY_LONG_RATIO = 2
const ABSURDLY_LONG_MARGIN_MS = 10 * 60 * 1000
// The one shape that needs no comparison to be ruled out: a journey that rides
// most of the country to make a short trip, and spends the night doing it. Both
// halves are needed. The ratio alone would take Nahariya -> Karmiel, which is
// twice the straight line through Kiryat Motzkin because that is where the branch
// leaves, and Hadera-East -> Migdal Ha'emek, nearly five times it every hour of
// the day because no line joins the two. The hours alone would take the last
// train to Karmiel, three hours the same as every other train to Karmiel. Nothing
// that runs in daylight is both.
const GROSS_DETOUR_RATIO = 3
const ALL_NIGHT_MS = 4 * 60 * 60 * 1000
// A single connection may run to MAX_CONNECTION_MS, but nothing bounded a journey
// as a whole, so two changes could legally stack up over two hours of standing on
// platforms. Past this much waiting a journey has to be worth it: Jerusalem ->
// Pa'ate Modi'in at 03:32 is a seventeen-minute trip that spends 56 minutes at the
// airport and 42 more at Modi'in-Center. Well clear of the longest wait any
// daytime service asks for — Yavne-East -> Lehavim-Rahat changes at Be'er Sheva
// with 62 minutes to wait, every hour of the afternoon.
const LONG_TOTAL_WAIT_MS = 90 * 60 * 1000
// ...and how much later the rider may be asked to arrive in exchange for being
// spared it. Half an hour is the whole of what this rule may cost anyone. Without
// a bound it also took the night rides that are the only way to arrive early at
// all — Yokne'am -> Modi'in-Center leaves at 00:17 and gets in at 05:06, and the
// next way to make that trip lands at 08:14. That one is grim, but it is the only
// thing on offer for three hours, and that is the rider's call rather than ours.
const WAIT_IT_OUT_MS = 30 * 60 * 1000
// Among itineraries arriving at the same time, prefer fewer changes as long as the
// fewer-change option is at most this much longer than the shortest one.
const PREFER_FEWER_CHANGES_WINDOW_MS = 20 * 60 * 1000
// "Hide slow trains" catch-up rule: a route is hidden when another one leaving
// within this window arrives no more than the tolerance after it — waiting on the
// platform costs a few minutes of arrival at most, so the slower ride is noise.
const CATCH_UP_WAIT_MS = 60 * 60 * 1000
const CATCH_UP_ARRIVAL_TOLERANCE_MS = 15 * 60 * 1000
// ...but a direct train trailing the best itinerary by no more than this stays
// listed even so — not changing trains is worth a few minutes to most riders.
// Only the toggle hides a direct at all; the plain list never does.
const KEEP_DIRECT_WITHIN_MS = 15 * 60 * 1000
// Three changes is enough to reach the far north and south; beyond that a journey
// stops being one anybody would make.
const MAX_ONWARD_ROUNDS = 3 // first train + 3 onward trips => up to 3 transfers
// The client renders a whole day at once (no intra-day paging), so return the
// full day (midnight to midnight) rather than just the next handful of departures.
// These are safety valves only and must sit above any real single-day volume:
// the busiest station (Tel Aviv Savidor) sees ~420 boardable trains per day.
const MAX_RESULTS = 500
const MAX_FIRST_TRAINS_SCANNED = 1000

// Transfer-station preference (same trains & arrival, but a nicer place to change).
const TLV_STATIONS = new Set([3700, 4600, 4900, 3600]) // Savidor, HaShalom, HaHagana, University
const SAVIDOR_STATION = 3700
// The big interchanges people would rather change at than Tel Aviv: fewer
// crowds, and the platforms are easy. Be'er Sheva to Kiryat Motzkin is a nicer
// journey broken at Haifa Center than at HaHagana in the rush.
const POPULAR_CHANGE_STATIONS = new Set([
  2100, // Haifa Center - HaShmona
  5000, // Lod
  2800, // Binyamina
  5900, // Ashkelon
])
const TIGHT_CONNECTION_MS = 6 * 60 * 1000 // a "tight" change
const LONG_CONNECTION_MS = 30 * 60 * 1000 // a "long" change (wait > 30 min)
const SIMILAR_WINDOW_MS = 3 * 60 * 1000 // connection windows within this count as "about the same"

export type StopNode = {
  railId: number
  platform: number
  arrTs: number
  depTs: number
}

export type TripData = {
  tripKey: string
  trainNumber: number
  // Optional so schedule-only fixtures (tests) can omit it; always set when
  // loaded from the DB. The SIRI correlation index matches on it (= LineRef).
  routeId?: string
  stops: StopNode[] // ordered by stop_sequence; only mapped (non-null rail_id) stops
}

export type DayTrips = Map<string, TripData>

/** The service date a trip runs on, off its key ("YYYY-MM-DD#tripId"). */
export const serviceDateOf = (trip: TripData): string => trip.tripKey.slice(0, trip.tripKey.indexOf("#"))

export type PlanOptions = {
  // Drop a direct train that a faster direct train (departing later, arriving
  // earlier) shadows. Off by default; set by the app's "hide slow trains" toggle.
  hideSlowTrains?: boolean
  // Route every journey through this station
  viaStation?: number
}

export type Leg = { tripKey: string; boardIndex: number; alightIndex: number }

// arrival_time is the passenger-facing time at every station — the train then
// dwells until departure_time (Hadera West arrives 09:10, leaves 09:12, and the
// platform boards show 09:10). The exception is Tel Aviv Savidor Center (the
// central hub): its dwell is long enough that the meaningful time is when the
// train leaves, so show departure_time there.
const displayTs = (s: StopNode): number => (s.railId === SAVIDOR_STATION ? s.depTs : s.arrTs)

// Station coordinates, for telling a change that is on the way from one that
// doubles back. Straight-line distance is enough: the question is only whether a
// station lies beyond where you are going, not how the track runs.
const coords = new Map<number, { lat: number; lon: number }>(
  (stationsGeo as { id: string; lat: number; lon: number }[]).map((s) => [Number(s.id), { lat: s.lat, lon: s.lon }]),
)

/** Kilometres between two stations, or null when either is unknown to the geo data. */
const kmBetween = (a: number, b: number): number | null => {
  const from = coords.get(a)
  const to = coords.get(b)
  if (!from || !to) return null
  const rad = Math.PI / 180
  const h =
    0.5 -
    Math.cos((to.lat - from.lat) * rad) / 2 +
    (Math.cos(from.lat * rad) * Math.cos(to.lat * rad) * (1 - Math.cos((to.lon - from.lon) * rad))) / 2
  return 12742 * Math.asin(Math.sqrt(h))
}

/**
 * The angle at `vertex` between the direction to `a` and the direction to `b`, in
 * degrees (0 = the same way, 180 = straight back). Null when any of the three is
 * unknown to the geo data. Longitude is scaled by the latitude so the two axes
 * are in the same units; over a country this size that is exact enough to tell
 * "the way I am going" from "the way I came".
 */
const angleAt = (vertex: number, a: number, b: number): number | null => {
  const o = coords.get(vertex)
  const pa = coords.get(a)
  const pb = coords.get(b)
  if (!o || !pa || !pb) return null
  const rad = Math.PI / 180
  const scale = Math.cos(o.lat * rad)
  const ax = (pa.lon - o.lon) * scale
  const ay = pa.lat - o.lat
  const bx = (pb.lon - o.lon) * scale
  const by = pb.lat - o.lat
  const na = Math.hypot(ax, ay)
  const nb = Math.hypot(bx, by)
  if (na === 0 || nb === 0) return null
  return Math.acos(Math.max(-1, Math.min(1, (ax * bx + ay * by) / (na * nb)))) / rad
}

const toPlatform = (platformCode: string | null): number => {
  if (!platformCode) return 0
  const n = parseInt(platformCode, 10)
  return Number.isFinite(n) ? n : 0
}

// --- per-(feed, service date) trip cache ---------------------------------------

// Cache the in-flight Promise (not the resolved value) so concurrent requests for
// the same (feed, day) collapse onto one DB query instead of stampeding the pool;
// a rejected query is evicted so the next call retries.
const dayCache = new Map<string, Promise<DayTrips>>()
let lastFeedId: string | undefined

const loadDayTrips = (feedId: string, serviceDate: string): Promise<DayTrips> => {
  const cacheKey = `${feedId}#${serviceDate}`
  const cached = dayCache.get(cacheKey)
  if (cached) return cached

  const promise = sharedDayTrips(feedId, serviceDate)
  promise.catch(() => dayCache.delete(cacheKey)) // don't cache failures
  dayCache.set(cacheKey, promise)
  return promise
}

// A day of a feed never changes, so a data centre's isolates share one read of it: when they all turn to GTFS at once
// (requests/rail-fallback.ts), D1 refuses them as overloaded.
const SHARED_DAY_SECONDS = 24 * 60 * 60

const sharedDayTrips = async (feedId: string, serviceDate: string): Promise<DayTrips> => {
  const key = `gtfs-day/${feedId}/${serviceDate}`
  const shared = await readShared<[string, TripData][]>(key)
  if (shared) return new Map(shared)
  const trips = await fetchDayTrips(feedId, serviceDate)
  // An empty day may be a feed still loading.
  if (trips.size > 0) await writeShared(key, [...trips], SHARED_DAY_SECONDS)
  return trips
}

const fetchDayTrips = async (feedId: string, serviceDate: string): Promise<DayTrips> => {
  const { rows } = await query<{
    trip_id: string
    train_number: number
    route_id: string
    stop_sequence: number
    rail_id: number | null
    platform_code: string | null
    arr_offset_sec: number
    dep_offset_sec: number
  }>(
    `SELECT st.trip_id, t.train_number, t.route_id, st.stop_sequence, st.rail_id, st.platform_code,
            st.arr_offset_sec, st.dep_offset_sec
       FROM calendar_dates cd
       JOIN trips t       ON t.feed_id = cd.feed_id AND t.service_id = cd.service_id
       JOIN stop_times st ON st.feed_id = t.feed_id AND st.trip_id = t.trip_id
      WHERE cd.feed_id = ? AND cd.service_date = ?
      ORDER BY st.trip_id, st.stop_sequence`,
    [feedId, serviceDate],
  )

  const trips: DayTrips = new Map()
  for (const row of rows) {
    if (row.rail_id === null) continue // unmapped stop; mapping completeness is enforced at ingest
    const tripKey = `${serviceDate}#${row.trip_id}`
    let trip = trips.get(tripKey)
    if (!trip) {
      trip = {
        tripKey,
        trainNumber: row.train_number,
        routeId: row.route_id,
        stops: [],
      }
      trips.set(tripKey, trip)
    }
    trip.stops.push({
      railId: row.rail_id,
      platform: toPlatform(row.platform_code),
      arrTs: toEpochMs(serviceDate, row.arr_offset_sec),
      depTs: toEpochMs(serviceDate, row.dep_offset_sec),
    })
  }
  return trips
}

// The merged table a day's search runs over (D-1, D, D+1), and the itineraries
// planned on it. Both are pure functions of the feed and the request, so they are
// kept for as long as the feed is active and dropped together when it changes.
// Plans are legs over the table — a few hundred small objects per entry — so the
// bound is generous; the least recently used entry goes when it is reached.
const tableCache = new Map<string, Promise<DayTrips>>()
const planCache = new Map<string, Leg[][]>()
const MAX_CACHED_PLANS = 5_000

const loadTable = (feedId: string, serviceDates: string[]): Promise<DayTrips> => {
  const cacheKey = `${feedId}#${serviceDates.join(",")}`
  const cached = tableCache.get(cacheKey)
  if (cached) return cached

  const promise = (async () => {
    const allTrips: DayTrips = new Map()
    for (const serviceDate of serviceDates) {
      const dayTrips = await loadDayTrips(feedId, serviceDate)
      for (const [key, trip] of dayTrips) allTrips.set(key, trip)
    }
    return allTrips
  })()
  promise.catch(() => tableCache.delete(cacheKey)) // don't cache failures
  tableCache.set(cacheKey, promise)
  return promise
}

const cachedPlan = (cacheKey: string, plan: () => Leg[][]): Leg[][] => {
  const hit = planCache.get(cacheKey)
  if (hit) {
    // Re-insert so the map's order stays least-recently-used first.
    planCache.delete(cacheKey)
    planCache.set(cacheKey, hit)
    return hit
  }
  const legs = plan()
  if (planCache.size >= MAX_CACHED_PLANS) planCache.delete(planCache.keys().next().value!)
  planCache.set(cacheKey, legs)
  return legs
}

/** Keep only `feedId`'s entries in every cache — called when the active feed changes. */
const invalidateDayCacheForFeed = (feedId: string) => {
  for (const cache of [dayCache, tableCache, planCache]) {
    for (const key of cache.keys()) {
      if (!key.startsWith(`${feedId}#`)) cache.delete(key)
    }
  }
}

// --- station index -------------------------------------------------------------

// A boardable call: a trip at one of its stops other than the last. `ord` is the
// trip's position in the table, which is the order the search has always visited
// trips in and therefore the order ties between them are settled in.
//
// `depTs` here is the time the rider can be on the platform for it — `displayTs`,
// not the stop's departure. Outside Savidor a stop's departure is padding rather
// than a time anything happens at, so measuring a connection to it credits the
// rider with a minute or two that is not there: the 5-minute change at Tel Aviv
// University on the 07:02 out of Rosh Ha'Ayin is three minutes on the platform.
type Call = { trip: TripData; ord: number; index: number; depTs: number }

// Calls per station, sorted by departure, so a search round only touches the
// trips that leave a marked station inside the connection window rather than
// every trip in the table. Built once per table: a table is never changed after
// it is built, and one that has changed size is simply indexed again.
const stationCalls = new WeakMap<DayTrips, { size: number; calls: Map<number, Call[]> }>()

const callsByStation = (allTrips: DayTrips): Map<number, Call[]> => {
  const cached = stationCalls.get(allTrips)
  if (cached && cached.size === allTrips.size) return cached.calls

  const calls = new Map<number, Call[]>()
  let ord = 0
  for (const trip of allTrips.values()) {
    for (let i = 0; i < trip.stops.length - 1; i++) {
      const stop = trip.stops[i]
      let list = calls.get(stop.railId)
      if (!list) calls.set(stop.railId, (list = []))
      list.push({ trip, ord, index: i, depTs: displayTs(stop) })
    }
    ord++
  }
  for (const list of calls.values()) list.sort((a, b) => a.depTs - b.depTs || a.ord - b.ord || a.index - b.index)
  stationCalls.set(allTrips, { size: allTrips.size, calls })
  return calls
}

/** Index of the first call boardable at or after `depTs` in a list sorted by that time. */
const firstCallFrom = (list: Call[], depTs: number): number => {
  let lo = 0
  let hi = list.length
  while (lo < hi) {
    const mid = (lo + hi) >>> 1
    if (list[mid].depTs < depTs) lo = mid + 1
    else hi = mid
  }
  return lo
}

// --- planner -------------------------------------------------------------------

/**
 * Earliest-arrival onward journey (<= maxRounds transfers) seeded by a first train.
 *
 * Round-by-round RAPTOR, with labels kept **per round** rather than one global
 * best-per-station. That matters because of the maximum connection window: with a
 * ceiling in force, "arrives earliest" is not a dominating label. Reaching a hub
 * at 08:39 can be useless while reaching it at 09:25 connects, simply because the
 * earlier arrival would have to wait past the ceiling. A single global label
 * throws the 09:25 away for being worse and the journey disappears entirely.
 * Keeping each round's own labels also makes reconstruction exact: every step
 * back drops precisely one round, so a journey can never come out with more legs
 * than the budget that produced it.
 */
const completeJourney = (
  allTrips: DayTrips,
  firstTrip: TripData,
  boardIndex: number,
  target: number,
  limits: ConnectionLimits,
  maxRounds: number = MAX_ONWARD_ROUNDS,
): Leg[] | null => {
  const source = firstTrip.stops[boardIndex].railId
  type Label = { arr: number; leg: Leg }
  const rounds: Map<number, Label>[] = []

  // Round 0: ride the first train; every downstream stop is reachable "for free".
  const first = new Map<number, Label>()
  for (let j = boardIndex + 1; j < firstTrip.stops.length; j++) {
    const s = firstTrip.stops[j]
    const cur = first.get(s.railId)
    if (!cur || s.arrTs < cur.arr) {
      first.set(s.railId, {
        arr: s.arrTs,
        leg: { tripKey: firstTrip.tripKey, boardIndex, alightIndex: j },
      })
    }
  }
  rounds.push(first)

  const calls = callsByStation(allTrips)
  for (let round = 1; round <= maxRounds; round++) {
    const previous = rounds[round - 1]
    if (previous.size === 0) break
    // Each trip's earliest stop where the previous round lets us board within the
    // allowed connection window: at least the shortest change that station
    // supports, and no longer than the ceiling in force for this attempt. Only
    // the calls leaving a marked station inside that window can qualify, so those
    // are the only ones looked at: a binary search into the station's calls lands
    // on the first one late enough to make the change.
    const boardings = new Map<TripData, Call>()
    for (const [station, ready] of previous) {
      const list = calls.get(station)
      if (!list) continue
      // The floor depends on the call, so the search starts from the loosest one
      // it could be and each candidate is then held to the floor that applies to
      // it: staying on the same platform is a minute cheaper than crossing.
      const off = allTrips.get(ready.leg.tripKey)!.stops[ready.leg.alightIndex]
      const earliest = ready.arr + Math.min(limits.minAt(station, true), limits.minAt(station, false))
      const latest = ready.arr + limits.maxMs
      for (let k = firstCallFrom(list, earliest); k < list.length && list[k].depTs <= latest; k++) {
        const call = list[k]
        if (call.trip.tripKey === firstTrip.tripKey) continue
        if (call.depTs < ready.arr + limits.minAt(station, stayingPut(off, call.trip.stops[call.index]))) continue
        const boarding = boardings.get(call.trip)
        if (!boarding || call.index < boarding.index) boardings.set(call.trip, call)
      }
    }
    // Relax in the table's own order, so that of two trips reaching a station at
    // the same moment the label goes to the one it always went to.
    const current = new Map<number, Label>()
    for (const call of [...boardings.values()].sort((a, b) => a.ord - b.ord)) {
      const trip = call.trip
      for (let j = call.index + 1; j < trip.stops.length; j++) {
        const s = trip.stops[j]
        const existing = current.get(s.railId)
        if (!existing || s.arrTs < existing.arr) {
          current.set(s.railId, {
            arr: s.arrTs,
            leg: {
              tripKey: trip.tripKey,
              boardIndex: call.index,
              alightIndex: j,
            },
          })
        }
      }
    }
    if (current.size === 0) break
    rounds.push(current)
  }

  // The round that reaches the target soonest — fewest changes breaks a tie,
  // since rounds are searched in order and only a strictly earlier arrival wins.
  let bestRound = -1
  let bestArr = Infinity
  for (let r = 0; r < rounds.length; r++) {
    const label = rounds[r].get(target)
    if (label && label.arr < bestArr) {
      bestArr = label.arr
      bestRound = r
    }
  }
  if (bestRound < 0) return null

  // Walk back one round per step; the boarding station of a round-r leg is by
  // construction a station round r-1 reached.
  const legs: Leg[] = []
  let station = target
  for (let r = bestRound; r >= 0; r--) {
    const label = rounds[r].get(station)
    if (!label) return null
    legs.unshift(label.leg)
    station = allTrips.get(label.leg.tripKey)!.stops[label.leg.boardIndex].railId
  }
  return station === source ? legs : null
}

type Boarding = { station: number; window: number; transferTime: number }

/** Is transfer `a` a nicer place to change than `b`? (same trains & arrival either way) */
const isBetterTransfer = (a: Boarding, b: Boarding): boolean => {
  const aTight = a.window <= TIGHT_CONNECTION_MS
  const bTight = b.window <= TIGHT_CONNECTION_MS
  // Avoid a tight change when a roomier one is available.
  if (aTight !== bTight) return !aTight

  // Given a comfortable change either way, make it at one of the big
  // interchanges rather than in Tel Aviv. This sits after the tight-change test
  // on purpose: comfort is never bought with a connection you might miss, and
  // `optimizeTransfers` only ever considers stations both trains already call
  // at, so the trains and the arrival time are untouched either way.
  const aPopular = POPULAR_CHANGE_STATIONS.has(a.station)
  const bPopular = POPULAR_CHANGE_STATIONS.has(b.station)
  if (aPopular !== bPopular) return aPopular

  // In Tel Aviv, do an "extreme" change at Savidor (the central hub): one that's
  // very tight (<=6 min) or long (both wait > 30 min). This wins over a larger
  // window — for a long wait you'd rather sit at Savidor than another TLV stop.
  const bothLong = a.window > LONG_CONNECTION_MS && b.window > LONG_CONNECTION_MS
  if ((aTight || bothLong) && TLV_STATIONS.has(a.station) && TLV_STATIONS.has(b.station)) {
    const aSavidor = a.station === SAVIDOR_STATION
    const bSavidor = b.station === SAVIDOR_STATION
    if (aSavidor !== bSavidor) return aSavidor
  }

  // A clearly larger connection window is better, otherwise change as early as possible.
  if (Math.abs(a.window - b.window) > SIMILAR_WINDOW_MS) return a.window > b.window
  if (a.transferTime !== b.transferTime) return a.transferTime < b.transferTime
  return a.window > b.window
}

/**
 * Move each change to the nicest station the two trains share, keeping the same
 * trains and arrival time. The journey planner picks transfer points to minimise
 * arrival; this re-picks *where* to change for comfort (larger window > earliest >
 * Savidor for tight Tel Aviv changes). Mutates `legs` in place.
 */
const optimizeTransfers = (allTrips: DayTrips, legs: Leg[], limits: ConnectionLimits): void => {
  for (let i = 0; i < legs.length - 1; i++) {
    const f1 = allTrips.get(legs[i].tripKey)!
    const f2 = allTrips.get(legs[i + 1].tripKey)!
    const maxAlight2 = legs[i + 1].alightIndex

    // Earliest index F2 stops at each station, before it alights at this leg's end.
    const f2StationIndex = new Map<number, number>()
    for (let p2 = 0; p2 < maxAlight2; p2++) {
      const st = f2.stops[p2].railId
      if (!f2StationIndex.has(st)) f2StationIndex.set(st, p2)
    }

    // Best shared station to change at: ride F1 past its boarding stop, board F2.
    let best: (Boarding & { p1: number; p2: number }) | null = null
    for (let p1 = legs[i].boardIndex + 1; p1 < f1.stops.length; p1++) {
      const st = f1.stops[p1].railId
      const p2 = f2StationIndex.get(st)
      if (p2 === undefined) continue
      const window = displayTs(f2.stops[p2]) - f1.stops[p1].arrTs
      if (window < limits.minAt(st, stayingPut(f1.stops[p1], f2.stops[p2])) || window > limits.maxMs) continue
      const cand = {
        station: st,
        window,
        transferTime: f1.stops[p1].arrTs,
        p1,
        p2,
      }
      if (best === null || isBetterTransfer(cand, best)) best = cand
    }

    if (best) {
      legs[i].alightIndex = best.p1
      legs[i + 1].boardIndex = best.p2
    }
  }
}

const journeyArrivalTs = (allTrips: DayTrips, legs: Leg[]): number => {
  const last = legs[legs.length - 1]
  return allTrips.get(last.tripKey)!.stops[last.alightIndex].arrTs
}

const buildTrain = (allTrips: DayTrips, leg: Leg, realtime: RealtimeLookup): Train => {
  const trip = allTrips.get(leg.tripKey)!
  const board = trip.stops[leg.boardIndex]
  const alight = trip.stops[leg.alightIndex]

  // Live data (delay + platform changes) from the SIRI snapshot. Delay is the
  // boarding station's when known, else the train's latest — always vs the
  // *scheduled* time, so it composes with the displayed times below.
  const serviceDate = serviceDateOf(trip)
  const rt = (railId: number) => realtime(serviceDate, trip.trainNumber, railId)
  const livePlatform = (s: StopNode): number => rt(s.railId).platform ?? s.platform
  // A platform "change" needs both sides known: the schedule can be 0 (the
  // best-effort platform fetch missed it) and SIRI only covers monitored stops.
  const platformChanged = (s: StopNode): true | undefined => {
    const live = rt(s.railId).platform
    return live !== undefined && s.platform > 0 && live !== s.platform ? true : undefined
  }
  const stopCancelled = (s: StopNode): true | undefined => (rt(s.railId).status === "cancelled" ? true : undefined)

  // routeStations = the train's full run (the app indexes origin/dest into this).
  // Its arrivalTime is a bare "HH:mm" string, which the clients render verbatim.
  const routeStations: RouteStation[] = trip.stops.map((s) => ({
    stationId: s.railId,
    arrivalTime: localIsoFromTs(displayTs(s)).slice(11, 16),
    crowded: 0,
    platform: livePlatform(s),
    platformChanged: platformChanged(s),
    cancelled: stopCancelled(s),
  }))

  // stopStations = stops strictly between board and alight.
  const stopStations: StopStation[] = trip.stops.slice(leg.boardIndex + 1, leg.alightIndex).map((s) => ({
    stationId: s.railId,
    arrivalTime: localIsoFromTs(s.arrTs),
    departureTime: localIsoFromTs(displayTs(s)),
    platform: livePlatform(s),
    crowded: 0,
    platformChanged: platformChanged(s),
    cancelled: stopCancelled(s),
  }))

  const boardRt = rt(board.railId)
  return {
    trainNumber: trip.trainNumber,
    orignStation: board.railId,
    destinationStation: alight.railId,
    originPlatform: livePlatform(board),
    destPlatform: livePlatform(alight),
    freeSeats: 0,
    departureTime: localIsoFromTs(displayTs(board)),
    arrivalTime: localIsoFromTs(alight.arrTs),
    stopStations,
    handicap: 0,
    crowded: 0,
    trainPosition: { calcDiffMinutes: boardRt.delayMin },
    routeStations,
    isCancelled: boardRt.trainCancelled ? true : undefined,
    actualLastStationId: boardRt.liveDestRailId,
    originPlatformChanged: platformChanged(board),
    destPlatformChanged: platformChanged(alight),
  }
}

// epoch ms (already anchored at UTC midnight + offset) -> naive wall-clock ISO
const localIsoFromTs = (ts: number): string => new Date(ts).toISOString().slice(0, 19)

// Origin -> via, each completed with the earliest onward journey via -> destination.
// A train running straight through the via station stays one leg.
const planVia = (
  allTrips: DayTrips,
  fromStation: number,
  viaStation: number,
  toStation: number,
  queryTs: number,
  endTs: number,
  options: PlanOptions,
): Leg[][] => {
  const toVia = planLegs(allTrips, fromStation, viaStation, queryTs, endTs, options)
  if (toVia.length === 0) return []
  // Onward journeys may run past midnight
  const onward = planLegs(allTrips, viaStation, toStation, queryTs, Infinity, options)
  if (onward.length === 0) return []

  type Candidate = { legs: Leg[]; depTs: number; arrTs: number }
  const candidates: Candidate[] = []
  const seen = new Set<string>()
  for (const first of toVia) {
    const last = first[first.length - 1]
    const lastTrip = allTrips.get(last.tripKey)!
    const off = lastTrip.stops[last.alightIndex]
    const arrAtVia = off.arrTs

    let best: Leg[] | null = null
    let bestArr = Infinity
    for (const next of onward) {
      const board = allTrips.get(next[0].tripKey)!.stops[next[0].boardIndex]
      const stayingAboard = next[0].tripKey === last.tripKey && next[0].boardIndex === last.alightIndex
      if (!stayingAboard && displayTs(board) < arrAtVia + CONNECTION_LIMITS.minAt(viaStation, stayingPut(off, board))) continue
      const arr = journeyArrivalTs(allTrips, next)
      if (arr < bestArr) {
        bestArr = arr
        best = next
      }
    }
    if (!best) continue

    const legs =
      best[0].tripKey === last.tripKey
        ? [...first.slice(0, -1), { ...last, alightIndex: best[0].alightIndex }, ...best.slice(1)]
        : [...first, ...best]
    const boardAt = allTrips.get(legs[0].tripKey)!.stops[legs[0].boardIndex]
    const key = legs.map((l) => allTrips.get(l.tripKey)!.trainNumber).join("-") + "@" + displayTs(boardAt)
    if (seen.has(key)) continue
    seen.add(key)
    candidates.push({ legs, depTs: displayTs(boardAt), arrTs: bestArr })
  }

  // Same arrival: keep the one leaving latest
  const bestByArrival = new Map<number, Candidate>()
  for (const c of candidates) {
    const held = bestByArrival.get(c.arrTs)
    if (!held || c.depTs > held.depTs || (c.depTs === held.depTs && c.legs.length < held.legs.length)) {
      bestByArrival.set(c.arrTs, c)
    }
  }
  return [...bestByArrival.values()]
    .sort((a, b) => a.depTs - b.depTs || a.arrTs - b.arrTs)
    .slice(0, MAX_RESULTS)
    .map((c) => c.legs)
}

/**
 * Pure planner: the itineraries for origin->destination from queryTs, over an
 * already-loaded trip table, as legs over that table. Lists trains by departure
 * (the app's UX), completing each with the earliest-arrival onward journey (<=3
 * transfers). Schedule only: live data is laid over the legs when they are built
 * into the response (buildTravel), which is what lets a plan be kept and reused.
 */
export const planLegs = (
  allTrips: DayTrips,
  fromStation: number,
  toStation: number,
  queryTs: number,
  endTs: number = Infinity,
  options: PlanOptions = {},
): Leg[][] => {
  const { viaStation, ...rest } = options
  if (viaStation !== undefined && viaStation !== fromStation && viaStation !== toStation) {
    return planVia(allTrips, fromStation, viaStation, toStation, queryTs, endTs, rest)
  }
  // Candidate first trains: those boardable at the origin within [queryTs, endTs].
  // endTs bounds the response to the requested day so it doesn't bleed into the
  // next one (which the client loads as a separate page) — but it is *inclusive*
  // and measured on the time the rider is shown, not on departure. The last train
  // out of Binyamina pulls in at 23:59 and leaves at 00:01, so it belongs to this
  // day; testing departure dropped it along with every onward journey, leaving
  // anyone there after 23:08 with nothing at all. Only the boarding is
  // bounded: a journey that departs in time may run well past midnight, which is
  // exactly what the last connections of the night do.
  //
  // Both ends of the window test the displayed time, and they have to agree: a
  // train that pulls into the origin at 23:58 and leaves at 00:03 belongs to the
  // night before, and testing the lower bound on departure while the upper one
  // used the displayed time let it head the following day's list.
  //
  // Each trip's first call at the origin inside the window, read off the station
  // index. Trips leaving at the same moment stay in the table's order.
  const originCalls = new Map<TripData, Call>()
  for (const call of callsByStation(allTrips).get(fromStation) ?? []) {
    const stop = call.trip.stops[call.index]
    if (displayTs(stop) < queryTs || displayTs(stop) > endTs) continue
    const first = originCalls.get(call.trip)
    if (!first || call.index < first.index) originCalls.set(call.trip, call)
  }
  const firstTrains = [...originCalls.values()]
    .sort((a, b) => a.depTs - b.depTs || a.ord - b.ord)
    .map((call) => ({
      tripKey: call.trip.tripKey,
      boardIndex: call.index,
      depTs: call.depTs,
    }))

  type Candidate = { legs: Leg[]; depTs: number; arrTs: number }
  let candidates: Candidate[] = []
  const seen = new Set<string>()
  let scanned = 0

  // Going out of your way to board a train that calls at the origin anyway is
  // never useful. Where you boarded it doesn't change when it arrives, so
  // catching it here instead leaves later, gets in at the same moment and saves
  // a change. The detour runs either way: forward, riding past your change to
  // meet the train further down (HaShalom -> Atlit, eight ways to meet the same
  // train 154), or backwards, riding north to Savidor to catch a southbound
  // train that stops at HaShalom three minutes later.
  //
  // Nothing else is asked of it. How long the rider would have to wait for that
  // train instead reads like it should matter — an hour on a platform is not the
  // same proposition as ten minutes — but it does not, because the alternative on
  // offer is not a better journey, it is the same journey without the detour.
  // Boarding here leaves later, gets in at the very same minute and saves a
  // change, so there is nothing for the earlier departure to be worth. The last
  // train out of Ben Gurion Airport ran to Jerusalem at 23:57 to meet train 700,
  // which calls at the airport itself 56 minutes later and reaches Herzliya at
  // 01:17 either way.
  //
  // Nor does the call have to fall inside the day being listed. It reads as though
  // it should — a call past midnight is never a first train here, so this page
  // loses the option — but the simpler boarding is still offered, on the next
  // day's page, which the client loads as the rider scrolls.
  const ridesToCatchATrainThatComesHere = (legs: Leg[], depTs: number): boolean =>
    legs.slice(1).some((leg) => {
      const trip = allTrips.get(leg.tripKey)!
      return trip.stops.some((stop, i) => stop.railId === fromStation && i < leg.alightIndex && displayTs(stop) >= depTs)
    })

  type Itinerary = { legs: Leg[]; arrTs: number }
  const planOnward = (trip: TripData, boardIndex: number): Itinerary | null => {
    const legs = completeJourney(allTrips, trip, boardIndex, toStation, CONNECTION_LIMITS)
    return legs && legs.length > 0 ? { legs, arrTs: journeyArrivalTs(allTrips, legs) } : null
  }

  for (const ft of firstTrains) {
    if (candidates.length >= MAX_RESULTS * 2 || scanned >= MAX_FIRST_TRAINS_SCANNED) break
    scanned++
    const trip = allTrips.get(ft.tripKey)!

    const itineraries: Itinerary[] = []
    const directAlight = trip.stops.findIndex((s, idx) => idx > ft.boardIndex && s.railId === toStation)
    if (directAlight > ft.boardIndex) {
      itineraries.push({
        legs: [
          {
            tripKey: ft.tripKey,
            boardIndex: ft.boardIndex,
            alightIndex: directAlight,
          },
        ],
        arrTs: trip.stops[directAlight].arrTs,
      })
      // Riding a direct train to the end isn't always the best use of it: some take
      // the long way round, and getting off to change arrives sooner (Netivot ->
      // Herzliya, where train 638 loops via the east and a change in Tel Aviv saves
      // ~28 min). Offer that too — the direct train stays listed alongside it.
      const withChange = planOnward(trip, ft.boardIndex)
      const directArrTs = trip.stops[directAlight].arrTs
      if (withChange && withChange.legs.length > 1 && journeyArrivalTs(allTrips, withChange.legs) < directArrTs) {
        itineraries.push(withChange)
      }
    } else {
      const onward = planOnward(trip, ft.boardIndex)
      if (onward) itineraries.push(onward)
    }

    for (const { legs } of itineraries) {
      // An itinerary is identified by its own trains and its own departure, not by
      // the train we happened to seed the search with. The two can differ: the
      // onward search may reach the destination on a journey that boards a later
      // train back at the origin and never uses the seed at all (HaMifrats ->
      // Savidor, seeded by the 06:21 east-bound 62, comes back as "board 105 at
      // 07:19"). That journey is the very one the 105 seed produces, so keying on
      // the seed listed it two or three times over, and left `depTs` describing a
      // train the rider never boards — which then fed the sort and the
      // same-arrival tiebreak.
      const board = allTrips.get(legs[0].tripKey)!.stops[legs[0].boardIndex]
      const key = legs.map((l) => allTrips.get(l.tripKey)!.trainNumber).join("-") + "@" + displayTs(board)
      if (seen.has(key)) continue
      seen.add(key)

      if (legs.length > 1) optimizeTransfers(allTrips, legs, CONNECTION_LIMITS)

      // Tested once the change has been placed, not before: moving where the rider
      // gets off carries the next leg further back up the line, so a journey can
      // start doubling back only after the transfer is optimised (Ashdod-Ad Halom
      // -> Be'er Sheva, riding out at 23:52 to meet train 289, which calls at
      // Ashdod itself at 00:21).
      if (ridesToCatchATrainThatComesHere(legs, displayTs(board))) continue

      const lastLeg = legs[legs.length - 1]
      candidates.push({
        legs,
        // Ordered and compared on the time the rider is *shown*, not the moment
        // the train pulls out. Where a train dwells at the origin the two differ,
        // and ranking by the hidden one puts an itinerary displaying 05:54 ahead
        // of one displaying 05:55 — so anyone arriving at 05:55 reads the first
        // as already gone and loses the connection it still had (Ofakim -> Ahihud).
        depTs: displayTs(board),
        arrTs: allTrips.get(lastLeg.tripKey)!.stops[lastLeg.alightIndex].arrTs,
      })
    }
  }

  const changesOf = (c: Candidate) => c.legs.length - 1

  // A change only makes sense at a station between where you start and where you
  // are going. Two ways it can fall outside that: farther from the destination
  // than the origin is, which means riding backwards (Hadera-West to Tel Aviv by
  // way of Binyamina); or farther from the origin than the destination is, which
  // means riding straight past your stop to double back (Tel Aviv HaHagana to
  // Kfar Habad by way of Lod-Gane Aviv, eight minutes beyond it on the same
  // line). Straight-line distance settles both — the question is only where the
  // station sits, not how the track runs.
  //
  // Sometimes going out of the way is the only way, so this only applies when
  // another journey already covers the same trip. A change genuinely between the
  // two ends is never touched: Netivot to Herzliya through Tel Aviv is nearer
  // Herzliya than Netivot is and nearer Netivot than Herzliya is.
  const endToEnd = kmBetween(fromStation, toStation)
  const detours = new Map<Candidate, boolean>() // a pure property of the itinerary; settle it once
  const leavesTheCorridor = (c: Candidate): boolean => {
    let detour = detours.get(c)
    if (detour === undefined) {
      detour =
        endToEnd !== null &&
        c.legs.slice(0, -1).some((leg) => {
          const changeAt = allTrips.get(leg.tripKey)!.stops[leg.alightIndex].railId
          const toDestination = kmBetween(changeAt, toStation)
          const fromOrigin = kmBetween(fromStation, changeAt)
          return (toDestination !== null && toDestination > endToEnd) || (fromOrigin !== null && fromOrigin > endToEnd)
        })
      detours.set(c, detour)
    }
    return detour
  }

  // A change that starts the journey in the wrong direction: back past the origin,
  // or out beyond the destination. One test at each end, and either is enough —
  // Ashkelon to Netanya by way of Binyamina never turns back on itself at
  // Ashkelon, it simply runs 40 km past Netanya to come back down.
  const wrongWay = new Map<Candidate, boolean>() // a pure property of the itinerary; settle it once
  const ridesTheWrongWay = (c: Candidate): boolean => {
    let wrong = wrongWay.get(c)
    if (wrong === undefined) {
      wrong = c.legs.slice(0, -1).some((leg) => {
        const changeAt = allTrips.get(leg.tripKey)!.stops[leg.alightIndex].railId
        const behindTheOrigin = angleAt(fromStation, changeAt, toStation)
        const beyondTheDestination = angleAt(toStation, changeAt, fromStation)
        return (
          (behindTheOrigin !== null && behindTheOrigin >= WRONG_WAY_DEGREES) ||
          (beyondTheDestination !== null && beyondTheDestination >= WRONG_WAY_DEGREES)
        )
      })
      wrongWay.set(c, wrong)
    }
    return wrong
  }

  // What one journey gives back against another, counted across both ends of the
  // trip: the difference in when they leave alongside the difference in when they
  // land — which is the difference in how long they take.
  const givesBack = (c: Candidate, other: Candidate) => c.arrTs - c.depTs - (other.arrTs - other.depTs)
  const wastedTimeFor = (c: Candidate) => (leavesTheCorridor(c) ? DETOUR_WASTED_TIME_MS : WASTED_TIME_MS)

  // Two departures this close are one departure to anyone planning a trip: nobody
  // sets out for the 07:14 when there is a 07:13. So a journey that goes the wrong
  // way round is also measured against what leaves just before it — on what it
  // gives back over the whole trip, never on arrival alone, since the earlier
  // start is a cost the rider pays. Atlit -> Tel Aviv HaShalom is the shape, every
  // hour of the day: the 07:14 rides *north* to Hof HaCarmel to change onto a
  // train that gets in at 08:34, a minute behind the direct that gets in at 08:04.
  //
  // Only journeys that set out the wrong way are judged like this, and that is the
  // point of the rule rather than a detail of it. A slower route that runs the
  // right way is a real alternative — it calls where the direct train does not, it
  // goes by way of a hub with a seat and a fast train on the other side — and
  // someone who reaches the platform a minute late is glad it is listed. Lod to
  // Ashdod through Tel Aviv HaHagana is that trip, and people choose it. A journey
  // that begins by going backwards offers none of it: it is slower *because* it is
  // the wrong direction, and the minute it saves the rider buys nothing.
  //
  // Five minutes is the width of the window. Wider and the rule takes journeys
  // that are the best there is for whoever arrives after the earlier train has
  // gone. Atlit's own 16:22 shows why: nine minutes behind the 16:13 direct and
  // half an hour slower, it still has anyone who missed the 16:13 in Tel Aviv
  // before the 17:13 would. Hadera-West -> Tel Aviv University at 21:21 likewise:
  // it changes at Binyamina and lands 22:03, well behind the 20:56 direct, but 25
  // minutes after it is another departure altogether, and the next direct does
  // not leave until 21:56.
  const nearMissed = (c: Candidate, other: Candidate) =>
    changesOf(c) > 0 &&
    ridesTheWrongWay(c) &&
    changesOf(other) <= changesOf(c) &&
    other.depTs < c.depTs &&
    other.depTs >= c.depTs - SAME_DEPARTURE_MS &&
    givesBack(c, other) >= wastedTimeFor(c)

  // Default view: withhold nothing a rider could actually use. Someone on the
  // platform can only board what is still to come, so an option is not dropped merely
  // because something else is faster — not when a later train overtakes it by a
  // few minutes, and not when another itinerary happens to land on the same
  // minute. Both of those stay listed; hiding them is strictly opt-in, via
  // `hideSlowTrains` below.
  //
  // The one thing filtered here is noise rather than choice: journeys that ride
  // out of the way to meet a train calling at the origin anyway (see
  // ridesToCatchATrainThatComesHere), and itineraries landing on a minute another
  // already covers.
  if (!options.hideSlowTrains) {
    // Drop journeys that take far longer than the best way to make this trip and
    // that something else already covers. Both conditions matter: the length test
    // alone would hide the last slow train of the night, so a route only goes if
    // another one leaving no earlier, with no more changes, also arrives no later
    // — which makes this incapable of delaying anyone. Direct trains are never
    // dropped, however far round they go.

    // Riding most of the country to make a short trip, and spending the night
    // doing it. Alone among the rules here this one needs nothing to compare
    // against, which is the whole point: where the timetable offers a single way
    // to make a trip, that way sets the standard and so excuses itself, however
    // absurd it is. Jerusalem -> Pa'ate Modi'in on a Saturday night was the only
    // listing there was — out to the airport at 23:36, north to Akko, and back
    // down to Modi'in at 05:54, six and a quarter hours for half an hour's trip.
    //
    // Judged on the ground rather than on the timetable: the straight lines from
    // the origin through each change to the destination, against the straight
    // line between the two ends.
    const ridesRoundTheCountry = (c: Candidate): boolean => {
      if (endToEnd === null || endToEnd <= 0) return false
      const points = [
        fromStation,
        ...c.legs.slice(0, -1).map((leg) => allTrips.get(leg.tripKey)!.stops[leg.alightIndex].railId),
        toStation,
      ]
      let travelled = 0
      for (let i = 0; i < points.length - 1; i++) {
        const hop = kmBetween(points[i], points[i + 1])
        if (hop === null) return false
        travelled += hop
      }
      return travelled > endToEnd * GROSS_DETOUR_RATIO
    }

    const waiting = (c: Candidate): number => {
      let total = 0
      for (let i = 0; i < c.legs.length - 1; i++) {
        const off = allTrips.get(c.legs[i].tripKey)!.stops[c.legs[i].alightIndex]
        const on = allTrips.get(c.legs[i + 1].tripKey)!.stops[c.legs[i + 1].boardIndex]
        total += displayTs(on) - off.arrTs
      }
      return total
    }

    // How much changing is reasonable depends on what is actually running, and
    // that changes through the day: the express that makes the trip in one go
    // exists at rush hour and nowhere near midnight. So the standard is the
    // quickest journey still to come from this departure onwards, never the
    // quickest of the whole day — otherwise the morning express would rule out
    // the only three-change route anybody can take at eleven at night.
    //
    // Against that standard, one change more is a fair price for leaving at a
    // different time; two more is not. Where the quickest way itself needs three,
    // three is what the trip costs and the cap follows it.
    const capFor = (quickestChanges: number) => (quickestChanges >= 3 ? quickestChanges : Math.min(quickestChanges + 1, 2))

    const shortest = Math.min(...candidates.map((c) => c.arrTs - c.depTs))
    const absurd = new Set<Candidate>()
    const coveredArrByChanges: number[] = []
    const briskestAheadByChanges: number[] = []
    let quickestAhead = Infinity
    let quickestAheadChanges = 0
    for (const c of [...candidates].sort((a, b) => b.depTs - a.depTs || a.arrTs - b.arrTs)) {
      const changes = changesOf(c)
      let covered = Infinity
      let briskestAhead = Infinity
      for (let k = 0; k <= changes; k++) {
        covered = Math.min(covered, coveredArrByChanges[k] ?? Infinity)
        briskestAhead = Math.min(briskestAhead, briskestAheadByChanges[k] ?? Infinity)
      }
      const duration = c.arrTs - c.depTs
      const farTooLong = duration > shortest + ABSURDLY_LONG_MARGIN_MS && duration > shortest * ABSURDLY_LONG_RATIO
      // `candidates` is walked latest-departure first, so this running best is
      // exactly "the quickest thing still leaving at or after this one", with the
      // candidate itself included — a journey that is the quickest available can
      // never be capped away.
      if (duration < quickestAhead) {
        quickestAhead = duration
        quickestAheadChanges = changes
      }
      // No coverage needed for this one: nothing else has to exist for a journey
      // that goes the long way round the country all night to be the wrong answer.
      // Waiting for the morning is better, and the morning is on the next page.
      if (changes > 0 && duration > ALL_NIGHT_MS && ridesRoundTheCountry(c)) {
        absurd.add(c)
        continue
      }
      // Spending an hour and a half on platforms is only worth it if the journey
      // buys something with it. The comparison is against journeys leaving later,
      // and it is the one place a survivor may land slightly after this one: what
      // the rider gets back is counted across both ends, so setting out an hour
      // later to arrive nineteen minutes later still gives back forty-one minutes
      // of the night. Nothing leaving later at all means this is the last of them
      // and it stays, which is what keeps the 19:49 out of Bet Shemesh — the last
      // train north, 51 minutes of it waiting at Haifa Center.
      if (
        changes > 0 &&
        waiting(c) > LONG_TOTAL_WAIT_MS &&
        duration - briskestAhead >= WASTED_TIME_MS &&
        covered - c.arrTs <= WAIT_IT_OUT_MS
      ) {
        absurd.add(c)
        continue
      }
      // The rest only when something else already covers the journey. Dimona to
      // Yokne'am at 10:17 needs three changes and there is no quicker way for six
      // hours — capping it would leave that rider waiting all afternoon.
      if (changes > 0 && (farTooLong || changes > capFor(quickestAheadChanges)) && covered <= c.arrTs) {
        absurd.add(c)
        continue
      }
      coveredArrByChanges[changes] = Math.min(coveredArrByChanges[changes] ?? Infinity, c.arrTs)
      briskestAheadByChanges[changes] = Math.min(briskestAheadByChanges[changes] ?? Infinity, duration)
    }
    if (absurd.size > 0) candidates = candidates.filter((c) => !absurd.has(c))

    // One itinerary per arrival minute: two journeys landing together are the
    // same offer to a rider, so keep the one that leaves latest (see the tiebreak
    // below for why).
    //
    // With one exception, which is the whole point: **a direct train is never
    // collapsed away.** Dropping them is what made a HaShalom -> Savidor search
    // hide trains that were genuinely there to board.
    const listed: Candidate[] = []
    const bestByArrival = new Map<number, Candidate>()
    for (const c of candidates) {
      if (changesOf(c) === 0) {
        listed.push(c)
        continue
      }
      // Of two journeys landing at the same minute, the one that leaves later is
      // strictly better — the difference is time spent standing on a platform,
      // and it buys nothing. That beats a smaller change count, because the extra
      // change costs nothing either when the arrival is already fixed. Yavne West
      // -> Dimona is the case that matters: three trains all day, and keeping the
      // 09:03 over the 09:25 leaves anyone arriving at 09:10 with nothing until
      // 16:43.
      const best = bestByArrival.get(c.arrTs)
      if (!best || c.depTs > best.depTs || (c.depTs === best.depTs && changesOf(c) < changesOf(best))) {
        bestByArrival.set(c.arrTs, c)
      }
    }
    listed.push(...bestByArrival.values())

    // Finally, drop a journey that buys nothing at all: it lands on the same
    // minute as one with fewer changes that leaves no earlier, so taking it means
    // setting out sooner and changing more to arrive at the same moment. Kiryat
    // Motzkin -> Tel Aviv University is the shape — riding out to Akko at 21:20 to
    // wait for train 135, which calls at Kiryat Motzkin at 22:04 and reaches the
    // university at 23:28 either way. Whoever could catch the dropped one can
    // catch the survivor, so this cannot delay anybody.
    const atArrival = new Map<number, Candidate[]>()
    for (const c of listed) {
      const group = atArrival.get(c.arrTs)
      if (group) group.push(c)
      else atArrival.set(c.arrTs, [c])
    }
    // And drop one that something else beats outright. The survivor has to leave
    // no earlier, change no more often and arrive no later; on top of that it has
    // to be better in a way a rider would feel — either it gets there
    // CLEARLY_BETTER_MS sooner, or it gives back WASTED_TIME_MS of the day once
    // the extra wait at the origin is counted alongside the later arrival.
    //
    // The second is what catches Ra'anana West -> Lod: 27 minutes of waiting to
    // arrive 4 minutes sooner. The first catches a journey that simply lands well
    // behind. Neither touches the small trades, which are worth listing.
    //
    // Direct trains are exempt, and a journey is only ever measured against ones
    // with no more changes than itself, so a change-route can never displace a
    // simpler one. The survivor may also be the departure just before (see
    // nearMissed). Either way it lands no later than what it beats, and landing
    // with it, leaves later — so walk earliest-arrival first and everything that
    // could beat a journey has already been seen. Compare only against survivors,
    // so nothing is dropped in favour of something itself dropped.
    const beatenBy = (c: Candidate, other: Candidate) =>
      nearMissed(c, other) ||
      (changesOf(other) <= changesOf(c) &&
        other.depTs >= c.depTs &&
        other.arrTs <= c.arrTs &&
        // Getting there meaningfully sooner settles it: a journey at :08 has nothing
        // to offer while something at :15 leaves after it and still arrives first.
        // Off-peak, when nothing follows, the :08 is the best there is and stays —
        // which falls out of comparing each departure only against what actually
        // departs after it.
        (other.arrTs <= c.arrTs - CLEARLY_BETTER_MS || givesBack(c, other) >= wastedTimeFor(c)))

    const outclassed = new Set<Candidate>()
    const survivors: Candidate[] = []
    for (const c of [...listed].sort((a, b) => a.arrTs - b.arrTs || b.depTs - a.depTs)) {
      // Direct trains are exempt from all of it. Every one is a real train leaving
      // the origin for the destination, and a rider looking for one expects to see
      // it whatever else the timetable offers around it.
      if (changesOf(c) > 0 && survivors.some((other) => beatenBy(c, other))) {
        outclassed.add(c)
        continue
      }
      survivors.push(c)
    }

    const worthwhile = listed.filter((c) => {
      const changes = changesOf(c)
      if (changes === 0) return true
      if (outclassed.has(c)) return false
      return !atArrival.get(c.arrTs)!.some((other) => changesOf(other) < changes && other.depTs >= c.depTs)
    })

    worthwhile.sort((a, b) => a.depTs - b.depTs || a.arrTs - b.arrTs)
    return worthwhile.slice(0, MAX_RESULTS).map((c) => c.legs)
  }

  // --- "hide slow trains" -------------------------------------------------------
  // Everything below runs only under the app's toggle.

  // Collapse itineraries that arrive at the same moment: whichever leaves latest
  // wins, since the earlier ones cost more time on the platform for nothing.
  // Among those arriving together, prefer the shortest — but if a route with
  // fewer changes arrives at the same time and is at most 20 min longer, prefer
  // it (fewer changes beats a small time saving).
  const byArrival = new Map<number, Candidate[]>()
  for (const c of candidates) {
    const list = byArrival.get(c.arrTs)
    if (list) list.push(c)
    else byArrival.set(c.arrTs, [c])
  }

  const chosen: Candidate[] = []
  for (const list of byArrival.values()) {
    const minDuration = Math.min(...list.map((c) => c.arrTs - c.depTs))
    const eligible = list.filter((c) => c.arrTs - c.depTs - minDuration <= PREFER_FEWER_CHANGES_WINDOW_MS)
    eligible.sort((a, b) => changesOf(a) - changesOf(b) || b.depTs - a.depTs)
    chosen.push(eligible[0])
  }

  // Drop dominated itineraries: one that departs no later AND arrives no earlier
  // than another with the same or fewer changes is strictly worse. More changes
  // never dominate fewer. Also drop a route a *later* departure catches up with
  // (isCaughtUp) and one that rides the same first train too far
  // (sameFirstTrainKey). Walk latest-departure first, keeping one only if it
  // beats the best arrival so far at its change count or below.
  chosen.sort((a, b) => b.depTs - a.depTs || a.arrTs - b.arrTs)
  const kept: Candidate[] = []
  const minArrByChanges: number[] = [] // index = change count, value = best arrival among kept
  const minArrByFirstTrain = new Map<string, number>() // best arrival among kept, per first train
  let bestArrKept = Infinity // best arrival among kept, at any change count

  // Two itineraries boarding the same train at the same time differ only in how far
  // you ride it: the "direct" Netivot->Herzliya (train 638, arriving 12:41) is the
  // same 10:43 boarding as changing off it in Tel Aviv (12:13), just 28 min worse.
  // There's no earlier departure to trade against, so we show only the faster one.
  const sameFirstTrainKey = (c: Candidate) => `${allTrips.get(c.legs[0].tripKey)!.trainNumber}@${c.depTs}`

  // True when a route already kept leaves within the hour after `c`, needs no more
  // changes, and still arrives within the tolerance of it — take that one instead.
  // `kept` is filled latest-departure first, so its tail holds the departures
  // closest after `c`; stop as soon as one leaves past the wait window.
  const isCaughtUp = (c: Candidate, changes: number) => {
    for (let i = kept.length - 1; i >= 0; i--) {
      const other = kept[i]
      if (other.depTs > c.depTs + CATCH_UP_WAIT_MS) break
      if (changesOf(other) <= changes && other.arrTs <= c.arrTs + CATCH_UP_ARRIVAL_TOLERANCE_MS) return true
    }
    return false
  }

  for (const c of chosen) {
    const changes = changesOf(c)
    const firstTrain = sameFirstTrainKey(c)
    let minArr = Infinity
    for (let k = 0; k <= changes; k++) minArr = Math.min(minArr, minArrByChanges[k] ?? Infinity)

    // Even with the toggle on, a direct train that trails the best option on
    // offer by only a few minutes stays listed: riders will spend them happily
    // to avoid a change. Only a *substantially* slower direct train is hidden.
    const slightlySlowerDirect = changes === 0 && c.arrTs <= bestArrKept + KEEP_DIRECT_WITHIN_MS
    if (!slightlySlowerDirect) {
      if (c.arrTs >= minArr) continue
      if (isCaughtUp(c, changes)) continue
    }

    // Riding the same train at the same time, just further, is not an alternative
    // departure — it is one boarding, and the only question is whether you stay on
    // past your change. There's no waiting to trade against, so the allowance for a
    // slightly slower direct doesn't apply and only the faster of the two is shown.
    // Compared against a *kept* route only: if the faster ride on this train was
    // itself dropped, this one is the best actually listed and has to stay.
    const minArrSameTrain = minArrByFirstTrain.get(firstTrain)
    if (minArrSameTrain !== undefined && minArrSameTrain < c.arrTs) continue

    kept.push(c)
    minArrByChanges[changes] = Math.min(minArrByChanges[changes] ?? Infinity, c.arrTs)
    minArrByFirstTrain.set(firstTrain, Math.min(minArrByFirstTrain.get(firstTrain) ?? Infinity, c.arrTs))
    bestArrKept = Math.min(bestArrKept, c.arrTs)
  }

  // The toggle hides more than the plain list, never less, so the departure just
  // before a journey rules it out here too (nearMissed). Walked in departure
  // order against what is already shown, so that departure has been settled
  // first — and a journey is only ever dropped in favour of one that is listed.
  kept.sort((a, b) => a.depTs - b.depTs)
  const shown: Candidate[] = []
  for (const c of kept) {
    if (!shown.some((other) => nearMissed(c, other))) shown.push(c)
  }
  return shown.slice(0, MAX_RESULTS).map((c) => c.legs)
}

type Travel = RailApiGetRoutesResult["result"]["travels"][number]

/** One itinerary in the response shape, with the live data laid over its legs. */
const buildTravel = (allTrips: DayTrips, legs: Leg[], realtime: RealtimeLookup): Travel => {
  const trains = legs.map((leg) => buildTrain(allTrips, leg, realtime))
  return {
    departureTime: trains[0].departureTime,
    arrivalTime: trains[trains.length - 1].arrivalTime,
    freeSeats: 0,
    travelMessages: [],
    trains,
  }
}

/** The planned itineraries (planLegs) built into the response shape. */
export const planTravels = (
  allTrips: DayTrips,
  fromStation: number,
  toStation: number,
  queryTs: number,
  endTs: number = Infinity,
  realtime: RealtimeLookup = zeroRealtimeLookup,
  options: PlanOptions = {},
): RailApiGetRoutesResult["result"]["travels"] =>
  planLegs(allTrips, fromStation, toStation, queryTs, endTs, options).map((legs) => buildTravel(allTrips, legs, realtime))

export type ScheduleType = "ByDeparture" | "ByArrival"

export const searchTrain = async (
  fromStation: number,
  toStation: number,
  date: string,
  _hour: string,
  _scheduleType: ScheduleType = "ByDeparture",
  options: PlanOptions = {},
): Promise<RailApiGetRoutesResult> => {
  const feed = await getActiveFeed()
  if (!feed) {
    logger?.error(logNames.gtfs.noActiveFeed)
    return { result: { travels: [] } }
  }

  // A daily cron ingests a new feed and flips the active one; evict day caches from
  // now-inactive feeds so they don't accumulate for the process lifetime.
  if (lastFeedId !== undefined && lastFeedId !== feed.feedId) {
    invalidateDayCacheForFeed(feed.feedId)
  }
  lastFeedId = feed.feedId

  // Return the requested day's full timetable from midnight — even for today —
  // ignoring the client's time-of-day. The client renders the whole day and
  // scrolls to the relevant departure itself.
  const effectiveHour = "00:00"

  // The relevant service days merged into one trip table, kept per feed and day.
  const serviceDates = railServiceDatesForQuery(date, effectiveHour)
  const allTrips = await loadTable(feed.feedId, serviceDates)

  const queryTs = toEpochMs(date, parseOffsetSec(effectiveHour))
  const endTs = toEpochMs(addDays(date, 1), 0) // inclusive bound: 24:00:00 still counts as today

  // Live delays/platforms from the SIRI poller Durable Object. Never
  // rejects; missing/stale snapshots degrade to schedule-only results. Read on
  // every request: only the schedule-side plan is kept, and the live data is
  // laid over it fresh each time.
  const realtime = makeRealtimeLookup(await getRealtimeSnapshot())

  // The plan is a pure function of the feed, the day and the request, so it is
  // computed once and kept for as long as the feed is active.
  const planKey = `${feed.feedId}#${date}#${fromStation}#${toStation}#${options.hideSlowTrains ? 1 : 0}#${options.viaStation ?? ""}`
  const legs = cachedPlan(planKey, () => planLegs(allTrips, fromStation, toStation, queryTs, endTs, options))

  // Scheduled platforms are baked into stop_times.platform_code at ingest, so the
  // response already carries them (loadDayTrips reads them) — no per-request API call.
  return {
    result: {
      travels: legs.map((itinerary) => buildTravel(allTrips, itinerary, realtime)),
    },
  }
}

export { invalidateDayCacheForFeed, loadDayTrips }

/**
 * The trips of the service day around a naive Israel wall-clock time and of its neighbours
 * (the days the planner would load): late trains of yesterday still run after midnight, and
 * tomorrow's first departures matter late in the evening. One map, keyed by trip key.
 */
export const loadTripsAround = async (feedId: string, nowNaiveMs: number): Promise<DayTrips> => {
  const nowIso = toIsoString(nowNaiveMs)
  const serviceDates = railServiceDatesForQuery(nowIso.slice(0, 10), nowIso.slice(11, 16))
  const days = await Promise.all(serviceDates.map((date) => loadDayTrips(feedId, date)))
  const trips: DayTrips = new Map()
  for (const day of days) for (const [key, trip] of day) trips.set(key, trip)
  return trips
}
// The search core alone, for tests that check it against a reference implementation.
export { completeJourney, CONNECTION_LIMITS, onTheSameFace }
export type { ConnectionLimits }
