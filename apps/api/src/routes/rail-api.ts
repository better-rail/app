import { Elysia } from "elysia"

import { logNames, logger } from "../logs"
import { config } from "../config"
import { ProxyRequest, proxySearchTrainRequest, proxyTimetableSearch, proxyViaSearch, railProxy, toViaSearch } from "./proxy"
import { searchTrain, ScheduleType } from "../requests/gtfs-route-api"
import { withAlternativeTravels } from "../requests/alternative-stations"
import { withGtfsFallback } from "../requests/rail-fallback"
import { createRateLimiter } from "../utils/rate-limiter"
import { json, jsonBody, mountedPath, rateLimited } from "./helpers"

const toScheduleType = (value: unknown): ScheduleType =>
  value === "ByArrival" || value === 2 || value === "2" ? "ByArrival" : "ByDeparture"

const toFlag = (value: unknown): boolean => value === true || value === "true" || value === 1 || value === "1"

type Reply = { status: number; body: unknown }

const isServiceDate = (value: unknown): value is string =>
  typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))

const isStationId = (value: number) => Number.isInteger(value) && value > 0

// Run a GTFS-backed timetable search and reply with the emulated
// `{ result: { travels } }` shape the Israel Railways API used to return.
// `hideSlowTrains` is the app's "hide slow trains" toggle; absent (widgets, old
// clients) every direct train is listed.
const runTimetableSearch = async (params: {
  fromStation: unknown
  toStation: unknown
  date: unknown
  hour: unknown
  scheduleType: unknown
  hideSlowTrains?: unknown
  viaStation?: unknown
  /** Add the alternative stations' trains (requests/alternative-stations.ts). Only the apps' own search shows them. */
  withAlternative?: boolean
}): Promise<Reply> => {
  try {
    const viaStation = Number(params.viaStation)
    const fromStation = Number(params.fromStation)
    const toStation = Number(params.toStation)
    const { date } = params
    if (!isServiceDate(date) || !isStationId(fromStation) || !isStationId(toStation)) {
      logger.warn(logNames.gtfs.search.invalidParams, {
        fromStation: params.fromStation,
        toStation: params.toStation,
        date,
      })
      return { status: 400, body: { error: "Invalid search parameters" } }
    }
    const search = (from: number, to: number, via?: number) =>
      searchTrain(from, to, date, String(params.hour), toScheduleType(params.scheduleType), {
        hideSlowTrains: toFlag(params.hideSlowTrains),
        viaStation: via,
      })

    if (viaStation > 0) return { status: 200, body: await search(fromStation, toStation, viaStation) }
    const asked = async () => ({ status: 200, body: await search(fromStation, toStation) })
    if (!params.withAlternative) return await asked()
    return await withAlternativeTravels({ fromStation, toStation, date }, asked, (from, to) => search(from, to))
  } catch (error: any) {
    logger.error(logNames.gtfs.search.failed, { error })
    return { status: 500, body: { error: "Failed to fetch rail data", message: error.message } }
  }
}

/** A 400 is the search's own fault, which GTFS wouldn't fix; anything else without travels is a failure. */
const failureOf = ({ status, body }: Reply): string | undefined => {
  const { result, message } = (body ?? {}) as { result?: { travels?: unknown } | null; message?: unknown }
  if (status === 400 || (status === 200 && Array.isArray(result?.travels))) return undefined
  return typeof message === "string" ? message : `HTTP ${status} without travels`
}

/** Marks a GTFS answer given in the rail API's place, so the apps can say so. Not when GTFS is the configured source. */
const markFallback = ({ status, body }: Reply): Reply => {
  const { result } = (body ?? {}) as { result?: object | null }
  return status === 200 && result
    ? { status, body: { ...(body as object), result: { ...result, source: "gtfs" } } }
    : { status, body }
}

// Exact, so that a made-up path the rail API refuses doesn't count as an outage.
const TIMETABLE_SEARCH_PATHS = ["/rjpa/api/v1/timetable/searchTrainForMobile", "/rjpa/api/v1/timetable/searchTrain"]
const isTimetableSearchPath = (path: string) => TIMETABLE_SEARCH_PATHS.includes(path)

// The response envelope the Israel Railways API wrapped every payload in.
// Retired endpoints keep answering with it (empty) so shipped clients render
// "no data" instead of erroring.
export const legacyEnvelope = (result: unknown) => ({
  creationDate: new Date().toISOString(),
  version: "1",
  successStatus: 1,
  statusCode: 200,
  errorMessages: null,
  result,
})

const MOUNT = "/api/v1/rail-api"

const toProxyRequest = (request: Request, body: unknown, query: Record<string, string | undefined>): ProxyRequest => {
  const { path, search } = mountedPath(request, MOUNT)
  return {
    method: request.method,
    path,
    search,
    contentType: request.headers.get("content-type"),
    body,
    ip: request.headers.get("cf-connecting-ip"),
    query,
  }
}

const railApiLimiter = createRateLimiter(10 * 60 * 1000, 1000)
const searchTrainLimiter = createRateLimiter(10 * 60 * 1000, 1000)

export const railApiRoutes = new Elysia()
  // Legacy GET `…/timetable/searchTrainLuzForDateTime` (old clients).
  // scheduleType arrives as "1" (ByDeparture) / "2" (ByArrival).
  .get(
    "/rail-api/rjpa/api/v1/timetable/searchTrainLuzForDateTime",
    async (ctx) => {
      const { fromStation, toStation, date, hour, scheduleType, hideSlowTrains, viaStation } = ctx.query
      const gtfs = () =>
        runTimetableSearch({
          fromStation,
          toStation,
          date,
          hour,
          scheduleType: scheduleType === "1" ? "ByDeparture" : "ByArrival",
          hideSlowTrains,
          viaStation,
        })
      const proxyRequest = toProxyRequest(ctx.request, undefined, ctx.query)
      const reply =
        config.railDataSource === "rail"
          ? await withGtfsFallback({
              date: String(date),
              rail: (timing) => proxySearchTrainRequest(proxyRequest, timing),
              gtfs: async () => markFallback(await gtfs()),
              failureOf,
            })
          : await gtfs()
      return json(ctx, reply.status, reply.body)
    },
    { beforeHandle: rateLimited(searchTrainLimiter) },
  )
  /**
   * `/rail-api/*` — the legacy Israel Railways API surface.
   *
   * Under `RAIL_DATA_SOURCE=gtfs` (the default) it's served in-house: the timetable
   * search endpoints run on GTFS/D1, and everything else (railupdates,
   * PopUpMessages, station info) is retired and answers with an empty legacy
   * envelope. Under `RAIL_DATA_SOURCE=rail` every path proxies upstream instead,
   * except change-station searches, which the rail API can't answer on its own. A timetable
   * search the upstream fails is answered from GTFS (requests/rail-fallback.ts).
   */
  .all(
    "/rail-api/*",
    async (ctx) => {
      const { path } = mountedPath(ctx.request, MOUNT)
      const method = ctx.request.method
      const body = jsonBody(ctx.body)

      const fromRail = config.railDataSource === "rail"
      const proxyRequest = toProxyRequest(ctx.request, body, ctx.query)

      if (method === "POST" && isTimetableSearchPath(path)) {
        const { fromStation, toStation, date, hour, scheduleType, hideSlowTrains, viaStation } = body
        const gtfs = () =>
          runTimetableSearch({
            fromStation,
            toStation,
            date,
            hour,
            scheduleType,
            hideSlowTrains,
            viaStation,
            withAlternative: true,
          })
        const viaSearch = toViaSearch(body)
        const reply = fromRail
          ? await withGtfsFallback({
              date: String(date),
              rail: (timing) => (viaSearch ? proxyViaSearch(viaSearch, timing) : proxyTimetableSearch(proxyRequest, timing)),
              gtfs: async () => markFallback(await gtfs()),
              failureOf,
            })
          : await gtfs()
        return json(ctx, reply.status, reply.body)
      }

      if (fromRail) {
        const reply = await railProxy(proxyRequest)
        return json(ctx, reply.status, reply.body)
      }

      // Station info is an object result in shipped clients (its screen crashes on
      // an array), so it gets null; the list endpoints get [].
      const result = path.includes("/Stations/GetStationInformation") ? null : []
      return json(ctx, 200, legacyEnvelope(result))
    },
    { beforeHandle: rateLimited(railApiLimiter) },
  )
