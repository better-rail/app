/**
 * stations.ts — `/stations`: what's around a train station.
 *
 *   GET /stations/3100/buses?time=1797598980000&locale=he  ->  { stationId, time, stops: [...], departures: [...] }
 *
 * The buses leaving the station's stops in the 30 minutes from `time` (epoch ms, a train's arrival; now when missing
 * or past), from Israel Railways' onward-transport endpoint (requests/station-buses.ts). It reads the rail API
 * whatever RAIL_DATA_SOURCE is, so it needs RAIL_URL / RAIL_API_KEY: 503 without them. An unknown station is a 404,
 * and a rail API that fails or times out a 502 / 504. No buses is a 200 with empty lists.
 */
import { Elysia } from "elysia"
import { z } from "zod"

import { stationsObject } from "../data/stations"
import { logNames, logger } from "../logs"
import { BUS_LOCALES, StationBusesUnavailable, getStationBuses } from "../requests/station-buses"
import { createRateLimiter } from "../utils/rate-limiter"
import { json, rateLimited } from "./helpers"

export const StationBusesQuery = z.object({
  time: z.coerce.number().int().positive().optional(),
  locale: z.enum(BUS_LOCALES).default("he"),
})

const limiter = createRateLimiter(10 * 60 * 1000, 1000)

export const stationRoutes = new Elysia({ prefix: "/stations" })
  .onBeforeHandle(rateLimited(limiter))
  .get("/:id/buses", async (ctx) => {
    const stationId = Number(ctx.params.id)
    if (!Number.isInteger(stationId) || !stationsObject[stationId]) return json(ctx, 404, { error: "Unknown station" })
    const query = StationBusesQuery.safeParse(ctx.query)
    if (!query.success)
      return json(ctx, 400, { error: "Expected `time` in epoch milliseconds and a `locale` of he, en, ar or ru" })

    try {
      return await getStationBuses(stationId, query.data.time, query.data.locale)
    } catch (error) {
      if (error instanceof StationBusesUnavailable) {
        logger.warn(logNames.stationBuses.unavailable, { error, stationId })
        return json(ctx, error.status, { error: "Bus departures are not available", message: error.message })
      }
      throw error
    }
  })
