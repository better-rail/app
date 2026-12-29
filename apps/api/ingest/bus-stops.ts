/**
 * bus-stops.ts — the bus stops the "buses from the station" screens need, out of the MOT feed's stops.
 *
 * SIRI answers in stop codes only, so two things come from GTFS: every stop's name and place (a bus can end
 * anywhere in the country), and which stops are a short walk from each train station. Measured on the
 * December 2026 feed:
 * - `stop_code` is the number on the sign and SIRI's `MonitoringRef`. A terminal has one row per platform plus a
 *   parent, all with the same code, name and place: 30,230 codes in all.
 * - `translations.txt` is GTFS's own table, keyed by the stop's id: `stops,stop_name,EN,<name>,<stop_id>`. It has EN and
 *   AR, no Russian. (The older israel-public-transportation.zip, which nothing loads, keys it by the Hebrew name.)
 */
import type { RailFeed } from "./parse"
import { haversineMeters, type MatchResult } from "./station-match"
import type { PayloadBusStop, PayloadStationBusStop } from "../src/ingest/payload"

/**
 * How far from the train station a stop still counts, in a straight line: about seven minutes on foot. Just enough
 * for the central bus stations of Karmiel (509 m) and Ra'anana (501 m).
 */
export const BUS_STOP_RADIUS_M = 550

/** A name as written on the sign: one space between words, and a real gershayim for the feed's `''`. */
export const tidyName = (name: string | undefined): string => (name ?? "").replace(/''/g, '"').replace(/\s+/g, " ").trim()

/** Stop id -> its name in the other languages. */
export type NameTranslations = Map<string, { en?: string; ar?: string }>

export const addTranslation = (translations: NameTranslations, row: Record<string, string>) => {
  if (row.table_name !== "stops" || row.field_name !== "stop_name") return
  const lang = row.language === "EN" ? "en" : row.language === "AR" ? "ar" : null
  const translation = tidyName(row.translation)
  if (!lang || !row.record_id || !translation) return
  const names = translations.get(row.record_id) ?? {}
  names[lang] = translation
  translations.set(row.record_id, names)
}

/** Every stop once, by the code on its sign. */
export const buildBusStops = ({
  stops,
  lightRailStopIds,
  translations,
}: Pick<RailFeed, "stops" | "lightRailStopIds" | "translations">): PayloadBusStop[] => {
  const lightRailCodes = new Set([...lightRailStopIds].map((id) => stops.get(id)?.stopCode))
  const byCode = new Map<string, PayloadBusStop>()
  for (const stop of stops.values()) {
    if (!stop.stopCode || byCode.has(stop.stopCode)) continue
    const names = translations.get(stop.stopId)
    byCode.set(stop.stopCode, {
      code: stop.stopCode,
      he: tidyName(stop.stopName),
      en: names?.en ?? null,
      ar: names?.ar ?? null,
      lat: stop.lat,
      lon: stop.lon,
      lightRail: lightRailCodes.has(stop.stopCode),
    })
  }
  return [...byCode.values()]
}

/**
 * The stops within `BUS_STOP_RADIUS_M` of each matched train station, nearest first, the trains' own stops left out. The
 * feed may split a station into several nodes: a stop is listed once, by its distance from the nearest of them.
 */
export const stationBusStops = (feed: RailFeed, match: MatchResult, busStops: PayloadBusStop[]): PayloadStationBusStop[] => {
  const trainStopIds = [...feed.platformToStationNode.keys(), ...feed.stationNodes.keys()]
  const trainCodes = new Set(trainStopIds.map((id) => feed.stops.get(id)?.stopCode))
  const placed = busStops.filter((stop) => stop.lat !== null && stop.lon !== null && !trainCodes.has(stop.code))

  const near = new Map<string, PayloadStationBusStop>()
  for (const { accepted, railId, gtfsStationId } of match.matches) {
    const node = feed.stationNodes.get(gtfsStationId)
    if (!accepted || !node || node.lat === null || node.lon === null) continue
    for (const stop of placed) {
      const distance = Math.round(haversineMeters(node.lat, node.lon, stop.lat!, stop.lon!))
      const key = `${railId}:${stop.code}`
      if (distance <= BUS_STOP_RADIUS_M && distance < (near.get(key)?.distance ?? Infinity)) {
        near.set(key, { railId, stopCode: stop.code, distance })
      }
    }
  }
  return [...near.values()].sort((a, b) => a.railId - b.railId || a.distance - b.distance)
}
