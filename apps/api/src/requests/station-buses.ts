/**
 * station-buses.ts — the buses leaving the stops around a train station, from the Ministry of Transport itself: the
 * times from its SIRI stop-monitoring API (siri/client.ts), the stops and every name from its GTFS feed
 * (requests/bus-stops.ts). Nothing here comes from Israel Railways.
 *
 * One request covers all of a station's stops for the hour. Measured December 2026:
 * - It answers in well under a second, and sees about four hours ahead; beyond that (and whenever no bus runs) the
 *   deliveries are empty.
 * - A visit's `ExpectedArrivalTime` is the prediction. `AimedArrivalTime` is mostly there only until the bus sets off.
 *   `VehicleLocation` is set once it's on the road, which is when the prediction is live.
 * - A visit is listed for a bus that ends at the stop too, which nobody can board.
 * - `OriginRef` never comes; `Order` and `OriginAimedDepartureTime` always do.
 * - A trip is listed once per vehicle assigned to it, up to five, each with its own time. `DatedVehicleJourneyRef` can't
 *   tell trips apart: it is "0" for many different ones.
 * - `ArrivalStatus` is in the spec, but no bus carried one.
 *
 * This module turns that into what the apps show: the stops by walking distance, and each departure with its line,
 * operator and destination by name.
 */
import { config } from "../config"
import { logNames, logger } from "../logs"
import { fetchStopMonitoring } from "../siri/client"
import type { NormalizedVisit } from "../siri/types"
import { type BusStop, type NearbyBusStop, busStopStore } from "./bus-stops"

export type BusLocale = "he" | "en" | "ar" | "ru"
export const BUS_LOCALES: BusLocale[] = ["he", "en", "ar", "ru"]

type Names = Record<BusLocale, string>

/** The answer before a language is picked, which is what the cache keeps. */
export type StationBusesSource = {
  stationId: number
  /** The start of the window, epoch ms */
  time: number
  stops: { code: string; names: Names; lat: number; lon: number; distance: number | null; lightRail: boolean }[]
  departures: {
    lineId: string
    routeId: string | null
    line: string
    operatorId: number | null
    destination: Names
    destinationLat: number | null
    destinationLon: number | null
    stopCode: string
    time: number
    scheduledTime: number | null
    live: boolean
  }[]
}

export type StationBuses = {
  stationId: number
  /** The start of the hour the departures cover, epoch ms */
  time: number
  /** The station's bus stops that have a departure, nearest first */
  stops: {
    /** The stop's public code, as printed on its sign */
    code: string
    name: string
    /** As on its sign, so that a search in Hebrew finds it in every language */
    hebrewName: string
    /** Metres from the train station in a straight line; null when the stop has no coordinates */
    distance: number | null
    lat: number
    lon: number
    /** Light rail calls here, which the apps list up front however far it is */
    lightRail: boolean
  }[]
  /** By time */
  departures: {
    /** The same for every departure of a line in one direction: operator, line number and direction */
    lineId: string
    /** The Ministry of Transport's id of this route (GTFS `route_id`, SIRI `LineRef`): one direction and variant of the line */
    routeId: string | null
    /** The line number as riders know it ("60א") */
    line: string
    operator: string | null
    /** The operator's brand colour, "#RRGGBB", for the line's badge; null for an operator without one here */
    color: string | null
    /** Where the bus ends; empty when the GTFS feed doesn't name it */
    destination: string
    /** The last stop's place, for a trip to it in a maps app; null when the feed doesn't place it */
    destinationLat: number | null
    destinationLon: number | null
    stopCode: string
    /** The expected departure, epoch ms */
    time: number
    /** By the timetable; null when SIRI sends none, as for most buses on the road */
    scheduledTime: number | null
    /** The bus is on the road, so `time` is a prediction from its position */
    live: boolean
  }[]
}

/**
 * The Ministry of Transport's operators (GTFS `agency.txt`, December 2026), by SIRI `OperatorRef`. `color` is the
 * operator's brand colour, read off its own website or logo that month (neither GTFS nor any published palette has
 * one); an operator whose brand couldn't be confirmed has none, and its lines get a neutral badge.
 */
const OPERATORS: Record<number, { he: string; en: string; color?: string }> = {
  2: { he: "רכבת ישראל", en: "Israel Railways" },
  3: { he: "אגד", en: "Egged", color: "#008761" },
  4: { he: "אלקטרה אפיקים תחבורה", en: "Electra Afikim Tahbura", color: "#A4CE4D" },
  5: { he: "דן", en: "Dan", color: "#205CAB" },
  6: { he: "ש.א.מ", en: "SAM" },
  7: { he: "נסיעות ותיירות", en: "Nazareth Travel & Tourism" },
  8: { he: "גי.בי.טורס", en: "GB Tours", color: "#D71C21" },
  10: { he: "מועצה אזורית אילות", en: "Eilot Regional Council" },
  14: { he: "נתיב אקספרס", en: "Nateev Express", color: "#F18A00" },
  15: { he: "מטרופולין", en: "Metropoline", color: "#FF8200" },
  16: { he: "סופרבוס", en: "Superbus", color: "#003E7E" },
  18: { he: "קווים", en: "Kavim", color: "#03296A" },
  20: { he: "כרמלית", en: "Carmelit", color: "#E28A07" },
  21: { he: "כפיר", en: "Kfir", color: "#007A8F" },
  22: { he: "תבל", en: "Tevel", color: "#D31718" },
  23: { he: "גלים", en: "Galim", color: "#00AEEF" },
  24: { he: "מועצה אזורית גולן", en: "Golan Regional Council" },
  25: { he: "אלקטרה אפיקים", en: "Electra Afikim", color: "#A4CE4D" },
  31: { he: "דן בדרום", en: "Dan BaDarom", color: "#154982" },
  32: { he: "דן באר שבע", en: "Dan Be'er Sheva", color: "#154982" },
  33: { he: "כבל אקספרס", en: "Cable Express", color: "#006FBA" },
  34: { he: "תנופה", en: "Tnufa", color: "#0F7AAD" },
  35: { he: "בית שמש אקספרס", en: "Beit Shemesh Express", color: "#F18A00" },
  37: { he: "אקסטרה", en: "Extra", color: "#F07D00" },
  38: { he: "אקסטרה ירושלים", en: "Extra Jerusalem", color: "#F07D00" },
  39: { he: "דן נתיבים", en: "Dan Netivim" },
  40: { he: "יונייטד טורס", en: "United Tours", color: "#FF0000" },
  135: { he: "דרך אגד עוטף ירושלים", en: "Derech Egged", color: "#1BBD77" },
}

/** Hebrew for a Hebrew app; the other languages get the Latin name. Null for an operator not listed. */
export const operatorName = (operatorId: number | null, locale: BusLocale): string | null => {
  const operator = operatorId === null ? undefined : OPERATORS[operatorId]
  if (!operator) return null
  return locale === "he" ? operator.he : operator.en
}

/** The operator's brand colour as "#RRGGBB", or null when none is listed. */
export const operatorColor = (operatorId: number | null): string | null =>
  (operatorId === null ? undefined : OPERATORS[operatorId])?.color ?? null

const EMPTY_NAMES: Names = { he: "", en: "", ar: "", ru: "" }

/** The feed has no Russian, and translates most stops but not all. */
const toNames = ({ he, en, ar }: BusStop): Names => ({ he, en: en ?? he, ar: ar ?? en ?? he, ru: en ?? he })

const placeOf = (stop: BusStop | undefined): { lat: number; lon: number } | undefined =>
  stop && stop.lat !== null && stop.lon !== null ? { lat: stop.lat, lon: stop.lon } : undefined

/** A SIRI time as epoch ms; undefined for a missing one or a year-1 placeholder. */
const siriTime = (value: string | undefined): number | undefined => {
  if (!value || value.startsWith("0001")) return undefined
  const ms = Date.parse(value)
  return Number.isFinite(ms) ? ms : undefined
}

/** The bus ends at this stop, so nobody boards it. A circular line's first stop is also its last, and does count. */
const endsHere = (visit: NormalizedVisit): boolean => visit.destinationRef === visit.monitoringRef && visit.order !== 1

const visitTime = (visit: NormalizedVisit): number | undefined => siriTime(visit.expectedArrival) ?? siriTime(visit.aimedArrival)

/**
 * Each trip's call at a stop once, though SIRI lists it for every vehicle assigned to the trip: the ones on the road, or
 * before any is, the earliest, so nobody misses it.
 */
const oncePerTrip = (visits: NormalizedVisit[]): NormalizedVisit[] => {
  const trips = new Map<string, NormalizedVisit[]>()
  visits.forEach((visit, index) => {
    const { monitoringRef, lineRef, publishedLineName, originAimedDeparture, order } = visit
    const trip = originAimedDeparture ? [monitoringRef, lineRef ?? publishedLineName, originAimedDeparture, order].join("|") : String(index)
    trips.set(trip, [...(trips.get(trip) ?? []), visit])
  })
  return [...trips.values()].flatMap((calls) => {
    const live = calls.filter((call) => call.location)
    return live.length > 0 ? live : [calls.reduce((first, call) => (visitTime(call)! < visitTime(first)! ? call : first))]
  })
}

/** Line numbers in the order riders expect: 8, 8א, 20, 142. */
const compareLines = new Intl.Collator("he", { numeric: true }).compare

/** SIRI's visits as the apps' departures, in every language. `named` has the destinations by code. */
export const normalizeStationBuses = (
  visits: NormalizedVisit[],
  nearby: NearbyBusStop[],
  named: Map<string, BusStop>,
  stationId: number,
  time: number,
): StationBusesSource => {
  const departures: StationBusesSource["departures"] = []
  const seen = new Set<string>()
  const boardable = visits.filter(
    (visit) => visitTime(visit) !== undefined && visit.arrivalStatus !== "cancelled" && !endsHere(visit),
  )
  for (const visit of oncePerTrip(boardable)) {
    const { monitoringRef: stopCode, destinationRef, directionRef, operatorRef } = visit
    const line = visit.publishedLineName?.trim()
    const expected = visitTime(visit)
    if (!line || expected === undefined) continue

    const operatorId = operatorRef === undefined ? NaN : Number(operatorRef)
    const lineId = [operatorRef ?? "", line, directionRef ?? ""].join(":")
    // The same line at the same stop and minute, listed twice
    const key = `${stopCode}|${lineId}|${destinationRef ?? ""}|${Math.floor(expected / 60_000)}`
    if (seen.has(key)) continue
    seen.add(key)

    const destination = destinationRef === undefined ? undefined : named.get(destinationRef)
    const destinationPlace = placeOf(destination)
    departures.push({
      lineId,
      routeId: visit.lineRef ?? null,
      line,
      operatorId: Number.isFinite(operatorId) ? operatorId : null,
      destination: destination ? toNames(destination) : EMPTY_NAMES,
      destinationLat: destinationPlace?.lat ?? null,
      destinationLon: destinationPlace?.lon ?? null,
      stopCode,
      time: expected,
      scheduledTime: siriTime(visit.aimedArrival) ?? null,
      live: visit.location !== undefined,
    })
  }
  departures.sort((a, b) => a.time - b.time || compareLines(a.line, b.line))

  const served = new Set(departures.map((departure) => departure.stopCode))
  const stops = nearby
    .filter((stop) => served.has(stop.code))
    .map((stop) => {
      const place = placeOf(stop)
      return {
        code: stop.code,
        names: toNames(stop),
        lat: place?.lat ?? 0,
        lon: place?.lon ?? 0,
        distance: stop.distance,
        lightRail: stop.lightRail,
      }
    })
    .sort((a, b) => a.distance - b.distance || a.code.localeCompare(b.code))

  return { stationId, time, stops, departures }
}

/**
 * A terminal's drop-off-only stop, which the MOT names after the terminal with "/הורדה" ("/Alight", "/Drop-Off", …):
 * where a line ends, but noise for a rider reading where it goes. "/Metronit Alight" says more, and stays.
 */
const DROP_OFF_SUFFIX = /\s*\/\s*(?:alight|disembark|drop[\s-]?off|הורדה|إنزال|نزول|تنزيل|высадка)\s*$/iu

/** A destination without its drop-off suffix; the name as it was when that's all it is */
export const busDestination = (name: string): string => name.replace(DROP_OFF_SUFFIX, "") || name

export const localizeStationBuses = (source: StationBusesSource, locale: BusLocale): StationBuses => ({
  stationId: source.stationId,
  time: source.time,
  stops: source.stops.map(({ names, ...stop }) => ({ ...stop, name: names[locale], hebrewName: names.he })),
  departures: source.departures.map(({ operatorId, destination, ...departure }) => ({
    ...departure,
    operator: operatorName(operatorId, locale),
    color: operatorColor(operatorId),
    destination: busDestination(destination[locale]),
  })),
})

/** Further ahead than this SIRI has nothing (it sees about four hours), so it isn't asked. */
export const BUSES_HORIZON_MS = 6 * 60 * 60_000

/**
 * The start of the window to ask for: the asked time to the minute, but never before now, which the rider can no
 * longer catch. Null when it's beyond the horizon.
 */
export const busesWindowStart = (asked: number | undefined, now = Date.now()): number | null => {
  const start = Math.max(asked ?? now, now)
  if (start - now > BUSES_HORIZON_MS) return null
  return Math.floor(start / 60_000) * 60_000
}

export class StationBusesUnavailable extends Error {
  constructor(
    message: string,
    public status: number,
  ) {
    super(message)
  }
}

/** SIRI usually answers in a fraction of a second, and the iOS app gives the whole request 15 seconds. */
const SIRI_TIMEOUT_MS = 8_000

/** One stop SIRI doesn't know, among others it answers for. */
const isUnknownStop = (error: string) => /no such stop|\bstop\b.*does not exist/i.test(error)

const fetchStationBuses = async (stationId: number, start: number, now: number, stops: BusStops): Promise<StationBusesSource> => {
  let nearby: NearbyBusStop[] | null
  try {
    nearby = await stops.near(stationId)
  } catch (error: any) {
    throw new StationBusesUnavailable(`Reading the bus stops failed: ${error?.message ?? error}`, 503)
  }
  if (!nearby) throw new StationBusesUnavailable("No GTFS feed with bus stops is loaded", 503)
  if (nearby.length === 0) return { stationId, time: start, stops: [], departures: [] }

  let answer: Awaited<ReturnType<typeof fetchStopMonitoring>>
  try {
    answer = await fetchStopMonitoring(
      nearby.map((stop) => stop.code),
      { preview: BUSES_PREVIEW, startTime: start > now ? start : undefined, timeoutMs: SIRI_TIMEOUT_MS },
    )
  } catch (error: any) {
    const message = String(error?.message ?? error)
    throw new StationBusesUnavailable(message, /timed out/.test(message) ? 504 : 502)
  }
  // SIRI reports a refusal (a revoked key) inside a 200: that's a failure, not a station without buses
  const refusal = answer.errors.find((error) => !isUnknownStop(error))
  if (refusal && answer.visits.length === 0) throw new StationBusesUnavailable(`SIRI answered: ${refusal}`, 502)

  const destinations = [...new Set(answer.visits.flatMap((visit) => visit.destinationRef ?? []))]
  let named: Map<string, BusStop>
  try {
    named = await stops.byCode(destinations)
  } catch (error: any) {
    throw new StationBusesUnavailable(`Reading the bus stops failed: ${error?.message ?? error}`, 503)
  }
  return normalizeStationBuses(answer.visits, nearby, named, stationId, start)
}

/** Buses move by the minute, and the apps ask again every minute while the rider looks. */
export const BUSES_MAX_AGE_MS = 30_000

// The Worker's own domain; the Cache API stores by URL but never fetches it.
const CACHE_URL = "https://api.better-rail.co.il/__cache/station-buses-siri"
const FETCHED_AT = "x-better-rail-fetched-at"

type BusStops = Pick<typeof busStopStore, "near" | "byCode">
type Deps = { cache?: Cache; now?: number; stops?: BusStops }

const defaultCache = (): Cache | undefined => (globalThis as { caches?: { default?: Cache } }).caches?.default

/** The apps show an hour. */
const BUSES_PREVIEW = "PT1H"

/**
 * The buses leaving the stops around `stationId` in the hour from `asked` (epoch ms; now when missing or past), by name
 * in `locale`. Every rider arriving on the same train asks for the same hour, so it is kept for `BUSES_MAX_AGE_MS` in
 * the Cache API (per data centre, missing under Bun). Throws `StationBusesUnavailable`.
 */
export const getStationBuses = async (
  stationId: number,
  asked: number | undefined,
  locale: BusLocale,
  { cache = defaultCache(), now = Date.now(), stops = busStopStore }: Deps = {},
): Promise<StationBuses> => {
  const start = busesWindowStart(asked, now)
  if (start === null) return { stationId, time: asked ?? now, stops: [], departures: [] }
  if (!config.siriUrl || !config.siriKey) throw new StationBusesUnavailable("SIRI isn't configured", 503)

  const key = `${CACHE_URL}?station=${stationId}&start=${start}`
  if (cache) {
    try {
      const hit = await cache.match(key)
      if (hit && now - Number(hit.headers.get(FETCHED_AT)) <= BUSES_MAX_AGE_MS) {
        return localizeStationBuses((await hit.json()) as StationBusesSource, locale)
      }
    } catch (error) {
      logger.warn(logNames.stationBuses.cacheFailed, { error, key })
    }
  }

  const source = await fetchStationBuses(stationId, start, now, stops)
  if (cache) {
    try {
      const headers = {
        "Content-Type": "application/json",
        "Cache-Control": `max-age=${BUSES_MAX_AGE_MS / 1000}`,
        [FETCHED_AT]: String(now),
      }
      await cache.put(key, new Response(JSON.stringify(source), { headers }))
    } catch (error) {
      logger.warn(logNames.stationBuses.cacheFailed, { error, key })
    }
  }
  return localizeStationBuses(source, locale)
}
