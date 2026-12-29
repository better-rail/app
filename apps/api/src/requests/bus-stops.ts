/**
 * bus-stops.ts — the active GTFS feed's bus stops: the ones around a train station, and any stop by the code on its
 * sign. The ingest picks them (ingest/bus-stops.ts); SIRI has codes only.
 */
import { getActiveFeed, query } from "../db"

export type BusStop = {
  code: string
  he: string
  /** Null when the feed doesn't translate the name. */
  en: string | null
  ar: string | null
  lat: number | null
  lon: number | null
}

export type NearbyBusStop = BusStop & {
  /** Metres from the train station in a straight line. */
  distance: number
  /** Light rail calls here. */
  lightRail: boolean
}

const COLUMNS = "s.stop_code AS code, s.name_he AS he, s.name_en AS en, s.name_ar AS ar, s.lat, s.lon"

export const busStopStore = {
  /** The stops around the station, nearest first; null when the active feed has no bus stops at all. */
  async near(stationId: number): Promise<NearbyBusStop[] | null> {
    const feed = await getActiveFeed()
    if (!feed) return null
    const { rows } = await query<BusStop & { distance: number; light_rail: number }>(
      `SELECT ${COLUMNS}, n.distance, s.light_rail
         FROM station_bus_stops n
         JOIN bus_stops s ON s.feed_id = n.feed_id AND s.stop_code = n.stop_code
        WHERE n.feed_id = ? AND n.rail_id = ?
        ORDER BY n.distance, s.stop_code`,
      [feed.feedId, stationId],
    )
    if (rows.length > 0) return rows.map(({ light_rail, ...stop }) => ({ ...stop, lightRail: light_rail === 1 }))
    // A station without stops, or a feed loaded before the ingest read them?
    const { rows: any } = await query(`SELECT 1 FROM station_bus_stops WHERE feed_id = ? LIMIT 1`, [feed.feedId])
    return any.length > 0 ? [] : null
  },

  async byCode(codes: string[]): Promise<Map<string, BusStop>> {
    const feed = codes.length > 0 ? await getActiveFeed() : null
    if (!feed) return new Map()
    // One bound parameter however many codes: D1 takes a hundred at most
    const { rows } = await query<BusStop>(
      `SELECT ${COLUMNS} FROM bus_stops s WHERE s.feed_id = ? AND s.stop_code IN (SELECT value FROM json_each(?))`,
      [feed.feedId, JSON.stringify(codes)],
    )
    return new Map(rows.map((stop) => [stop.code, stop]))
  },
}
