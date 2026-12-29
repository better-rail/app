/**
 * train-history.ts — GET /train-history?from=3700&to=2300&departure=2026-12-29T07:49:00&arrival=2026-12-29T08:51:00:
 * how the train of these times did on its last days (status/train-history.ts).
 */
import { Elysia } from "elysia"
import { z } from "zod"

import { logNames, logger } from "../logs"
import { getTrainHistory } from "../status/train-history"
import { createRateLimiter } from "../utils/rate-limiter"
import { json, rateLimited } from "./helpers"

const stationId = z.coerce.number().int().positive()
/** Zoneless: a time on Israel's clock */
const time = z.iso.datetime({ local: true }).refine((value) => !value.endsWith("Z"))
const TrainHistoryQuery = z.object({ from: stationId, to: stationId, departure: time, arrival: time })

const limiter = createRateLimiter(60 * 1000, 120)

export const trainHistoryRoutes = new Elysia().get(
  "/train-history",
  async (ctx) => {
    const query = TrainHistoryQuery.safeParse(ctx.query)
    if (!query.success) return json(ctx, 400, { error: "Expected `from`, `to`, and Israel times `departure` and `arrival`" })
    try {
      const history = await getTrainHistory(query.data)
      ctx.set.headers["cache-control"] = "public, max-age=300"
      return history
    } catch (error) {
      logger.error(logNames.trainHistory.failed, { ...query.data, error })
      return json(ctx, 500, { error: "Failed to read the train's history" })
    }
  },
  { beforeHandle: rateLimited(limiter) },
)
