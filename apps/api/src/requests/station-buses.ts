/**
 * station-buses.ts — the buses leaving a train station's stops, from Israel Railways' "תחבורת המשך" (onward
 * transport) endpoint: `GET /common/api/v1/MotUpdates/GetMotUpdatesByTrainStation?stationId=3100&startTime=2026-12-18 14:23`.
 *
 * The rail API answers with the Ministry of Transport's SIRI stop-monitoring deliveries for the bus stops it ties
 * to the station (one delivery per stop), covering the 30 minutes from `startTime` (so this module asks for two, an hour), plus `motStations`: the names
 * and coordinates of every stop code the deliveries mention. Measured December 2026:
 * - `startTime` is Israel wall-clock time. A missing one, one more than about an hour in the past, or an unknown
 *   station gets HTTP 400 "Invalid parameters".
 * - Beyond SIRI's horizon (a few hours ahead, and whenever no bus runs) the deliveries are empty.
 * - A visit's `expectedArrivalTime` is the prediction; `aimedArrivalTime` is sometimes "0001-01-01T00:00:00".
 *   `vehicleLocation` is set once the bus is on the road, which is when the prediction is live.
 * - The same line and minute can appear twice at a stop.
 * - `nameRu` is usually empty, and names carry doubled spaces and `''` for a gershayim.
 *
 * This module turns that into what the apps show: the stops by walking distance, and each departure with its line,
 * operator and destination by name.
 */
import stationsGeo from "../data/rail-stations-geo.json"
import { logNames, logger } from "../logs"
import { israelDateAndHour, israelEpoch } from "../utils/israel-time"
import { isRailApiConfigured, railApiFetch } from "./rail-api"

export type BusLocale = "he" | "en" | "ar" | "ru"
export const BUS_LOCALES: BusLocale[] = ["he", "en", "ar", "ru"]

type Names = Record<BusLocale, string>

/** The answer before a language is picked, which is what the cache keeps. */
export type StationBusesSource = {
  stationId: number
  /** The start of the window, epoch ms */
  time: number
  stops: { code: string; names: Names; lat: number; lon: number; distance: number | null }[]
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
    /** Metres from the train station in a straight line; null when the stop has no coordinates */
    distance: number | null
    lat: number
    lon: number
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
    /** Where the bus ends; empty when the rail API doesn't name it */
    destination: string
    /** The last stop's place, for a trip to it in a maps app; null when the rail API doesn't place it */
    destinationLat: number | null
    destinationLon: number | null
    stopCode: string
    /** The expected departure, epoch ms */
    time: number
    /** By the timetable; null when the rail API has none */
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

const geoById = new Map((stationsGeo as { id: string; lat: number; lon: number }[]).map((s) => [Number(s.id), s]))

/** Metres between two points, on a sphere. */
export const distanceMeters = (a: { lat: number; lon: number }, b: { lat: number; lon: number }): number => {
  const rad = (deg: number) => (deg * Math.PI) / 180
  const dLat = rad(b.lat - a.lat)
  const dLon = rad(b.lon - a.lon)
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2
  return 2 * 6_371_000 * Math.asin(Math.sqrt(h))
}

/** A name as written on the sign: one space between words, and a real gershayim for the rail API's `''`. */
const tidy = (name: unknown): string => (typeof name === "string" ? name.replace(/''/g, '"').replace(/\s+/g, " ").trim() : "")

const toNames = (station: any): Names => {
  const he = tidy(station?.nameHe)
  const en = tidy(station?.nameEn) || he
  return { he: he || en, en, ar: tidy(station?.nameAr) || en, ru: tidy(station?.nameRu) || en }
}

/** Where one of the rail API's `motStations` is; undefined without usable coordinates. */
const placeOf = (station: any): { lat: number; lon: number } | undefined => {
  const lat = Number(station?.latitude)
  const lon = Number(station?.longitude)
  return station && Number.isFinite(lat) && Number.isFinite(lon) && (lat !== 0 || lon !== 0) ? { lat, lon } : undefined
}

const EMPTY_NAMES: Names = { he: "", en: "", ar: "", ru: "" }

/** A SIRI time as epoch ms; undefined for a missing one or the rail API's year-1 placeholder. */
const siriTime = (value: unknown): number | undefined => {
  if (typeof value !== "string" || value.startsWith("0001")) return undefined
  const ms = israelEpoch(value)
  return Number.isFinite(ms) ? ms : undefined
}

/** Line numbers in the order riders expect: 8, 8א, 20, 142. */
const compareLines = (a: string, b: string) => a.localeCompare(b, "he", { numeric: true })

/** The rail API's answer (its `result`) as the apps' departures, in every language. */
export const normalizeStationBuses = (result: unknown, stationId: number, time: number): StationBusesSource => {
  const r = result as any
  const stationsByCode = new Map<string, any>()
  for (const station of Array.isArray(r?.motStations) ? r.motStations : []) {
    if (station?.code !== undefined && station?.code !== null) stationsByCode.set(String(station.code), station)
  }

  const deliveries = r?.motResponse?.siri?.serviceDelivery?.stopMonitoringDelivery
  const departures: StationBusesSource["departures"] = []
  const seen = new Set<string>()
  for (const delivery of Array.isArray(deliveries) ? deliveries : []) {
    for (const visit of Array.isArray(delivery?.monitoredStopVisit) ? delivery.monitoredStopVisit : []) {
      const journey = visit?.monitoredVehicleJourney
      const call = journey?.monitoredCall
      const stopCode = String(visit?.monitoringRef ?? call?.stopPointRef ?? "")
      const line = tidy(journey?.publishedLineName)
      const scheduledTime = siriTime(call?.aimedArrivalTime)
      const expected = siriTime(call?.expectedArrivalTime) ?? scheduledTime
      if (!stopCode || !line || expected === undefined) continue

      const operatorId = Number(journey?.operatorRef)
      const lineId = [journey?.operatorRef ?? "", line, journey?.directionRef ?? ""].join(":")
      // The same line at the same stop and minute, listed twice
      const key = `${stopCode}|${lineId}|${journey?.destinationRef ?? ""}|${Math.floor(expected / 60_000)}`
      if (seen.has(key)) continue
      seen.add(key)

      const destination = stationsByCode.get(String(journey?.destinationRef ?? ""))
      const destinationPlace = placeOf(destination)
      departures.push({
        lineId,
        routeId: journey?.lineRef != null && String(journey.lineRef) !== "" ? String(journey.lineRef) : null,
        line,
        operatorId: Number.isFinite(operatorId) && journey?.operatorRef != null ? operatorId : null,
        destination: destination ? toNames(destination) : EMPTY_NAMES,
        destinationLat: destinationPlace?.lat ?? null,
        destinationLon: destinationPlace?.lon ?? null,
        stopCode,
        time: expected,
        scheduledTime: scheduledTime ?? null,
        live: Boolean(journey?.vehicleLocation),
      })
    }
  }
  departures.sort((a, b) => a.time - b.time || compareLines(a.line, b.line))

  const origin = geoById.get(stationId)
  const stops: StationBusesSource["stops"] = []
  for (const code of new Set(departures.map((departure) => departure.stopCode))) {
    const station = stationsByCode.get(code)
    const place = placeOf(station)
    stops.push({
      code,
      names: station ? toNames(station) : EMPTY_NAMES,
      lat: place?.lat ?? 0,
      lon: place?.lon ?? 0,
      distance: place && origin ? Math.round(distanceMeters(origin, place)) : null,
    })
  }
  stops.sort((a, b) => (a.distance ?? Infinity) - (b.distance ?? Infinity) || a.code.localeCompare(b.code))

  return { stationId, time, stops, departures }
}

/**
 * A terminal's drop-off-only stop, which the MOT names after the terminal with "/הורדה" ("/Alight", "/Drop-Off", …):
 * where a line ends, but noise for a rider reading where it goes. "/Metronit Alight" says more, and stays.
 */
const DROP_OFF_SUFFIX = /\s*\/\s*(?:alight|disembark|drop[\s-]?off|הורדה|إنزال|نزول|تنزيل|высадка)\s*$/iu

/** A destination without its drop-off suffix; the name as it was when that's all it is */
export const busDestination = (name: string): string => name.replace(DROP_OFF_SUFFIX, "") || name

// Destinations are cleaned only here, after the merge, which tells departures apart by their names as the MOT gave them
export const localizeStationBuses = (source: StationBusesSource, locale: BusLocale): StationBuses => ({
  stationId: source.stationId,
  time: source.time,
  stops: source.stops.map(({ names, ...stop }) => ({ ...stop, name: names[locale] })),
  departures: source.departures.map(({ operatorId, destination, ...departure }) => ({
    ...departure,
    operator: operatorName(operatorId, locale),
    color: operatorColor(operatorId),
    destination: busDestination(destination[locale]),
  })),
})

/** Further ahead than this the rail API has nothing, so it isn't asked. */
export const BUSES_HORIZON_MS = 24 * 60 * 60_000

/**
 * The start of the window to ask for: the asked time to the minute, but never before now, which the rider can no
 * longer catch (and the rail API refuses a start more than about an hour old). Null when it's beyond the horizon.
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

const fetchStationBuses = async (stationId: number, start: number): Promise<StationBusesSource> => {
  const { date, hour } = israelDateAndHour(new Date(start).toISOString())
  const query = `stationId=${stationId}&startTime=${encodeURIComponent(`${date} ${hour}`)}`
  let response: Response
  try {
    response = await railApiFetch(`/common/api/v1/MotUpdates/GetMotUpdatesByTrainStation?${query}`, { retries: 1 })
  } catch (error: any) {
    throw new StationBusesUnavailable(
      error?.message ?? "The Israel Railways API didn't answer",
      error?.name === "TimeoutError" ? 504 : 502,
    )
  }
  // "Invalid parameters": a station the rail API ties no bus stops to. That's no buses, not a failure.
  if (response.status === 400) return { stationId, time: start, stops: [], departures: [] }
  if (!response.ok) throw new StationBusesUnavailable(`The Israel Railways API answered ${response.status}`, 502)
  let body: any
  try {
    body = await response.json()
  } catch {
    // The WAF's HTML page, served to a caller outside Israel (routes/proxy.ts `upstreamReply`)
    throw new StationBusesUnavailable("The Israel Railways API answered with a non-JSON body", 502)
  }
  return normalizeStationBuses(body?.result, stationId, start)
}

/** Buses move by the minute, and the apps ask again every minute while the rider looks. */
export const BUSES_MAX_AGE_MS = 30_000

// The Worker's own domain; the Cache API stores by URL but never fetches it.
const CACHE_URL = "https://api.better-rail.co.il/__cache/station-buses"
const FETCHED_AT = "x-better-rail-fetched-at"

type Deps = { cache?: Cache; now?: number }

const defaultCache = (): Cache | undefined => (globalThis as { caches?: { default?: Cache } }).caches?.default

/** The rail API answers for 30 minutes from `startTime`; the apps show an hour, so two windows are asked. */
export const BUSES_WINDOW_MS = 30 * 60_000
export const BUSES_SPAN_MS = 2 * BUSES_WINDOW_MS

/** One rail API window, kept for `BUSES_MAX_AGE_MS` in the Cache API (per data centre, missing under Bun). */
const windowSource = async (
  stationId: number,
  start: number,
  { cache, now }: { cache?: Cache; now: number },
): Promise<StationBusesSource> => {
  const key = `${CACHE_URL}?station=${stationId}&start=${start}`
  if (cache) {
    try {
      const hit = await cache.match(key)
      if (hit && now - Number(hit.headers.get(FETCHED_AT)) <= BUSES_MAX_AGE_MS) {
        return (await hit.json()) as StationBusesSource
      }
    } catch (error) {
      logger.warn(logNames.stationBuses.cacheFailed, { error, key })
    }
  }

  const source = await fetchStationBuses(stationId, start)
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
  return source
}

/**
 * Back-to-back windows as one answer: a departure on the boundary minute that an earlier window already lists appears
 * once, and the stops stay nearest first. Each window is already deduplicated by its journeys' destination ids, which
 * a departure no longer carries; so only departures from different windows are matched, and those by what they show.
 */
export const mergeStationBuses = (windows: StationBusesSource[]): StationBusesSource => {
  const [first] = windows
  const shown = (departure: StationBusesSource["departures"][number]) =>
    `${departure.stopCode}|${departure.lineId}|${departure.destination.he}|${Math.floor(departure.time / 60_000)}`
  const seen = new Set<string>()
  const departures = windows
    .flatMap((window) => {
      const fresh = window.departures.filter((departure) => !seen.has(shown(departure)))
      for (const departure of window.departures) seen.add(shown(departure))
      return fresh
    })
    .sort((a, b) => a.time - b.time || compareLines(a.line, b.line))
  const stops = new Map<string, StationBusesSource["stops"][number]>()
  for (const stop of windows.flatMap((window) => window.stops)) if (!stops.has(stop.code)) stops.set(stop.code, stop)
  return {
    stationId: first.stationId,
    time: first.time,
    stops: [...stops.values()].sort(
      (a, b) => (a.distance ?? Infinity) - (b.distance ?? Infinity) || a.code.localeCompare(b.code),
    ),
    departures,
  }
}

/**
 * The buses leaving `stationId`'s stops in the hour from `asked` (epoch ms; now when missing or past), by name in
 * `locale`. Every rider arriving on the same train asks for the same windows, so each is cached (`windowSource`).
 * Throws `StationBusesUnavailable`.
 */
export const getStationBuses = async (
  stationId: number,
  asked: number | undefined,
  locale: BusLocale,
  { cache = defaultCache(), now = Date.now() }: Deps = {},
): Promise<StationBuses> => {
  const start = busesWindowStart(asked, now)
  if (start === null) return { stationId, time: asked ?? now, stops: [], departures: [] }
  if (!isRailApiConfigured()) {
    logger.error(logNames.railApi.notConfigured)
    throw new StationBusesUnavailable("The Israel Railways API isn't configured", 503)
  }

  const windows = await Promise.all(
    Array.from({ length: BUSES_SPAN_MS / BUSES_WINDOW_MS }, (_, index) =>
      windowSource(stationId, start + index * BUSES_WINDOW_MS, { cache, now }),
    ),
  )
  return localizeStationBuses(mergeStationBuses(windows), locale)
}
