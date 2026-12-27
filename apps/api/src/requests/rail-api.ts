import { ScheduleType } from "./gtfs-route-api"
import { RailApiGetRoutesResult } from "../types/rail-response"
import { config } from "../config"
import { egressFetch } from "../utils/egress"
import { logNames, logger } from "../logs"
import { cachedTimetable } from "./rail-cache"
import { withTrainDelays } from "./rail-delays"

/**
 * The Israel Railways API — the data source the server used before the GTFS
 * migration, reachable again behind `RAIL_DATA_SOURCE=rail`, and the source of
 * the fares snapshot.
 *
 * Reachable from a Worker directly — but only with a User-Agent: rail.co.il sits
 * behind Cloudflare's WAF, which answers a request without one with an HTML
 * challenge page, and a Worker's fetch sends none by default. (Verified from a
 * deployed Worker, October 2026: the same request with any User-Agent gets JSON.)
 * The egress proxy (utils/egress.ts) is therefore not involved unless it is
 * configured to relay this host too.
 */

/** Sent on every rail API request; the WAF in front of rail.co.il rejects a request without one. */
export const RAIL_API_USER_AGENT = "better-rail-api/2.0 (+https://better-rail.co.il)"

export const isRailApiConfigured = () => Boolean(config.railUrl && config.railApiKey)

// Fail fast when the API hangs, before the client gives up.
const RAIL_API_TIMEOUT_MS = 10_000

const timeoutError = () => new DOMException("The Israel Railways API request timed out", "TimeoutError")

type RailFetchOptions = {
  method?: string
  headers?: Record<string, string>
  body?: string
  /** Extra attempts after a network error or a 5xx, with exponential backoff. */
  retries?: number
  /** Deadline for the whole call, retries and body read included. */
  timeoutMs?: number
  /**
   * Deadline for one attempt. A hung attempt is then given up and tried again while the whole call's deadline
   * allows, instead of using up that deadline. Defaults to `timeoutMs`: a hung call is not attempted again.
   */
  attemptTimeoutMs?: number
  /** Gives the call up early, for a caller that no longer needs the answer. */
  signal?: AbortSignal
}

/** The deadlines of a rail API request, for the calls that pass them on. */
export type RailRequestTiming = Pick<RailFetchOptions, "timeoutMs" | "attemptTimeoutMs">

/**
 * For a timetable search someone is waiting on. The rail API caches its searches, and a cached one answers in under
 * a second, but one it hasn't cached yet (a date or hour nobody asked for) takes it 7–13 seconds out of the Tel Aviv
 * stations (measured December 2026: Savidor ~7.5 s, HaHagana 10.5–11.5 s, HaShalom up to 13 s). The default deadline
 * cut every such search out of HaHagana. It still caches a search whose asker gave up, so a hung attempt is worth
 * trying again. It leaves GTFS time to answer instead (requests/rail-fallback.ts) inside the 30 seconds the app waits.
 */
export const INTERACTIVE_SEARCH_TIMING: RailRequestTiming = { timeoutMs: 20_000, attemptTimeoutMs: 15_000 }

/**
 * What is left of `timing` for a later request of the same call, `startedAt` being when the call began: one deadline
 * for both, so a second request can't run the call past what its caller waits. Undefined once none is left.
 */
export const timingLeft = (timing: RailRequestTiming, startedAt: number): RailRequestTiming | undefined => {
  const leftMs = (timing.timeoutMs ?? RAIL_API_TIMEOUT_MS) - (Date.now() - startedAt)
  if (leftMs <= 0) return undefined
  return { timeoutMs: leftMs, attemptTimeoutMs: Math.min(timing.attemptTimeoutMs ?? leftMs, leftMs) }
}

let answeredAt = 0

/** When the rail API last answered a timetable search in this isolate, for telling its answers from our cache's (requests/rail-fallback.ts). */
export const lastRailAnswerAt = () => answeredAt

/** `path` is appended to RAIL_URL as-is, query string included. */
export const railApiFetch = async (path: string, options: RailFetchOptions = {}): Promise<Response> => {
  if (!isRailApiConfigured()) {
    throw new Error("RAIL_DATA_SOURCE is 'rail' but RAIL_URL / RAIL_API_KEY are unset")
  }

  const {
    method = "GET",
    headers,
    body,
    retries = 0,
    timeoutMs = RAIL_API_TIMEOUT_MS,
    attemptTimeoutMs = timeoutMs,
    signal: callerSignal,
  } = options
  // A timer this call clears, not AbortSignal.timeout(): that one cannot be cancelled, and a Durable Object stays
  // awake (and billed) until its pending timers fire, so every ride tick was held open for the whole deadline.
  const controller = new AbortController()
  const { signal } = controller
  const deadline = setTimeout(() => controller.abort(timeoutError()), timeoutMs)
  const abortCall = () => controller.abort(callerSignal?.reason)
  if (callerSignal?.aborted) abortCall()
  callerSignal?.addEventListener("abort", abortCall)
  const init: RequestInit = {
    method,
    body,
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      "User-Agent": RAIL_API_USER_AGENT,
      ...headers,
      "Ocp-Apim-Subscription-Key": config.railApiKey,
    },
  }

  try {
    let lastError: unknown
    for (let attempt = 0; attempt <= retries; attempt++) {
      if (attempt > 0) await new Promise((resolve) => setTimeout(resolve, 2 ** attempt * 100))
      if (signal.aborted) {
        lastError = signal.reason
        break
      }

      // Aborted by its own deadline or the whole call's, whichever comes first.
      const attemptController = new AbortController()
      const abortAttempt = () => attemptController.abort(signal.reason)
      signal.addEventListener("abort", abortAttempt)
      const attemptDeadline =
        attemptTimeoutMs < timeoutMs ? setTimeout(() => attemptController.abort(timeoutError()), attemptTimeoutMs) : undefined

      try {
        const response = await egressFetch(`${config.railUrl}${path}`, { ...init, signal: attemptController.signal })
        // Only server-side failures are worth another attempt; a 4xx would repeat.
        if (response.status >= 500 && attempt < retries) continue
        const answer = await buffered(response)
        if (answer.ok && path.includes("/timetable/")) answeredAt = Date.now()
        return answer
      } catch (error) {
        lastError = error
        if (signal.aborted) break
      } finally {
        clearTimeout(attemptDeadline)
        signal.removeEventListener("abort", abortAttempt)
      }
    }

    throw lastError ?? new Error("Failed to reach the Israel Railways API")
  } finally {
    clearTimeout(deadline)
    callerSignal?.removeEventListener("abort", abortCall)
  }
}

const NULL_BODY_STATUSES = new Set([101, 204, 205, 304])

/** The response with its body already read, so the deadline covers the read and can be cleared before the caller parses it. */
const buffered = async (response: Response): Promise<Response> => {
  const body = NULL_BODY_STATUSES.has(response.status) ? null : await response.arrayBuffer()
  const headers = new Headers(response.headers)
  // The buffered bytes are already decoded; the upstream's framing headers no longer describe them.
  headers.delete("content-encoding")
  headers.delete("content-length")
  return new Response(body, { status: response.status, statusText: response.statusText, headers })
}

export type RailTimetableSearch = {
  fromStation: number
  toStation: number
  date: string
  hour: string
  scheduleType: ScheduleType
  languageId: string
}

/** A search's date, hour and schedule type: what its `startFromIndex` is computed from. */
type AskedTime = Pick<RailTimetableSearch, "date" | "hour" | "scheduleType">

/** Minutes past midnight of an `HH:mm` hour, or undefined when it isn't one. */
export const hourMinutes = (hour: string): number | undefined => {
  const match = /^(\d{1,2}):(\d{2})$/.exec(hour)
  return match ? Number(match[1]) * 60 + Number(match[2]) : undefined
}

const pad = (value: number) => String(value).padStart(2, "0")

/** The asked time in the shape of the rail API's travel times, or undefined for an hour that isn't `HH:mm`. */
const askedTimestamp = ({ date, hour }: AskedTime) => {
  const minutes = hourMinutes(hour)
  return minutes === undefined ? undefined : `${date}T${pad(Math.floor(minutes / 60))}:${pad(minutes % 60)}:00`
}

/**
 * The hour sent upstream for a timetable search. The rail API lists the whole day whatever the hour, but caches its
 * answers by a coarse time of day, so an uncached one costs 7–13 seconds out of the Tel Aviv stations. Asking at noon,
 * as the website (apps/web `apiHourFor`) and much of rail.co.il's own traffic do, finds the answer already cached far
 * more often than the hour the rider picked. Hours before 04:00 also list the previous service day, so they are sent
 * as asked.
 */
export const cacheFriendlyHour = (hour: string): string => {
  const minutes = hourMinutes(hour)
  return minutes === undefined || minutes < 4 * 60 ? hour : "12:00"
}

const travelTime = (scheduleType: ScheduleType) => (scheduleType === "ByArrival" ? "arrivalTime" : "departureTime")

/**
 * Whether the answer at the cache-friendly hour has no train at or after the asked time. Asked after the day's last
 * train, the rail API adds the next day's trains, which the answer at noon lacks, so that search is sent again as asked.
 */
export const asksAfterTheLastTrain = (result: RailApiGetRoutesResult | undefined, asked: AskedTime): boolean => {
  const travels = result?.result?.travels
  const timestamp = askedTimestamp(asked)
  if (!Array.isArray(travels) || !timestamp || cacheFriendlyHour(asked.hour) === asked.hour) return false
  const field = travelTime(asked.scheduleType)
  return !travels.some((travel) => travel[field] >= timestamp)
}

/** `result` with the `startFromIndex` the rail API gives for the asked hour, which the cache-friendly hour loses. */
export const withStartFromIndex = <T extends RailApiGetRoutesResult | undefined>(result: T, asked: AskedTime): T => {
  const travels = result?.result?.travels
  const timestamp = askedTimestamp(asked)
  if (!result || !Array.isArray(travels) || !timestamp) return result
  const field = travelTime(asked.scheduleType)
  const next = travels.findIndex((travel) => travel[field] >= timestamp)
  const startFromIndex = Math.max((next === -1 ? travels.length : next) - 1, 0)
  return { ...result, result: { ...result.result, startFromIndex } }
}

export type RailSearchOptions = {
  /** The deadlines of each rail API request. */
  timing?: RailRequestTiming
  /** Gives the search up early, for a caller that no longer needs the answer. */
  signal?: AbortSignal
  /** Answer from our own cache when it is fresh enough (requests/rail-cache.ts). Not for ride lookups, which need the delay. */
  cached?: boolean
}

/** A timetable search, in the API's own request shape. */
export const searchTimetableOnRailApi = async (
  search: RailTimetableSearch,
  { timing = {}, signal, cached = false }: RailSearchOptions = {},
): Promise<RailApiGetRoutesResult> => {
  const fetchAt = async (hour: string, timing: RailRequestTiming) => {
    const response = await railApiFetch("/rjpa/api/v1/timetable/searchTrainForMobile", {
      method: "POST",
      retries: 2,
      ...timing,
      signal,
      body: JSON.stringify({ methodName: "searchTrainLuzForDateTime", systemType: "1", ...search, hour }),
    })

    if (!response.ok) {
      throw new Error(`Israel Railways API responded with ${response.status}`)
    }

    return { status: 200, body: await response.json() }
  }
  const ask = async (hour: string, timing: RailRequestTiming) =>
    (cached ? await cachedTimetable(search, hour, () => fetchAt(hour, timing)) : await fetchAt(hour, timing))
      .body as RailApiGetRoutesResult

  const startedAt = Date.now()
  let result = await ask(cacheFriendlyHour(search.hour), timing)
  const left = asksAfterTheLastTrain(result, search) ? timingLeft(timing, startedAt) : undefined
  if (left) {
    // The first answer still lists the asked day, so it beats failing the search when the second one fails.
    result = await ask(search.hour, left).catch((error) => {
      if (signal?.aborted) throw error
      logger.warn(logNames.railApi.afterLastTrainFailed, { error, search })
      return result
    })
  }
  return withTrainDelays(withStartFromIndex(result, search))
}
