import { logNames, logger } from "../logs"
import { israelEpoch } from "../utils/israel-time"
import type { RailTimetableSearch } from "./rail-api"

/**
 * Our own cache of the rail API's timetable answers, in front of the rail API's. Its cache forgets a search in under
 * an hour, and one it hasn't cached takes 7–13 seconds out of the Tel Aviv stations (requests/rail-api.ts
 * `INTERACTIVE_SEARCH_TIMING`), so a pair nobody searched lately was slow every time.
 *
 * An answer carries each train's live delay (`etaDiffTimes`, requests/rail-delays.ts), and lists the whole day whatever hour
 * was asked (the website even asks every search at noon). So how old an answer may be depends on its trains, not on the
 * search: while one of them is about to leave or on its way, its delay is what a rider looks for, so the answer must be
 * about as fresh as the rail API's own; when none is, the delays rarely exist yet. Each answer is stored once, with
 * when it was fetched, and judged when it is read.
 *
 * Only searches someone waits on read it (the `/rail-api` proxy). Ride lookups always ask the rail API, for the delay.
 *
 * The Cache API is per data centre, which is enough: the riders are in Israel and reach one or two. It is missing in
 * Bun (the unit tests), where every search goes to the rail API.
 */

/** A train leaving within this many minutes is one a rider is about to catch. */
export const SOON_MINUTES = 45
/** How old an answer may be while one of its trains leaves soon or is on its way: about what the rail API's own delay lags anyway. */
export const SOON_MAX_AGE_MS = 60_000
/**
 * How old an answer may be when none of its trains leaves soon. A train can already be running from its first station
 * well before it reaches the rider's, so its delay can be old by this much at most.
 */
export const LATER_MAX_AGE_MS = 2 * 60 * 60_000

// The Worker's own domain; the Cache API stores by URL but never fetches it.
const CACHE_URL = "https://api.better-rail.co.il/__cache/rail-timetable"
const FETCHED_AT = "x-better-rail-fetched-at"

type Reply = { status: number; body: unknown }

type Deps = { cache?: Cache; now?: number }

const defaultCache = (): Cache | undefined => (globalThis as { caches?: { default?: Cache } }).caches?.default

type Travel = { departureTime?: string; arrivalTime?: string }

/**
 * How old `answer` may be at `now`: short while one of its travels is due to leave within `SOON_MINUTES` and hasn't
 * arrived yet by the timetable (a late train whose departure time has passed is still to catch), long otherwise.
 */
export const maxAgeMs = (answer: unknown, now = Date.now()): number => {
  const travels = (answer as { result?: { travels?: Travel[] } } | undefined)?.result?.travels
  if (!Array.isArray(travels)) return SOON_MAX_AGE_MS
  const soon = now + SOON_MINUTES * 60_000
  const live = travels.some((travel) => {
    const departure = israelEpoch(String(travel.departureTime))
    const arrival = israelEpoch(String(travel.arrivalTime))
    // A time it can't read counts as live, to keep the delay rather than guess.
    if (Number.isNaN(departure) || Number.isNaN(arrival)) return true
    return departure <= soon && arrival >= now
  })
  return live ? SOON_MAX_AGE_MS : LATER_MAX_AGE_MS
}

/** The cache key of the rail API's answer to `search` asked at `hour`. */
export const cacheKey = (search: RailTimetableSearch, hour: string, systemType = "1") => {
  const params = new URLSearchParams({
    from: String(search.fromStation),
    to: String(search.toStation),
    date: search.date,
    hour,
    scheduleType: search.scheduleType,
    language: search.languageId,
    systemType,
  })
  return `${CACHE_URL}?${params}`
}

const hasTravels = (body: unknown) => {
  const travels = (body as { result?: { travels?: unknown } } | undefined)?.result?.travels
  return Array.isArray(travels) && travels.length > 0
}

/**
 * The rail API's answer to `search` asked at `hour`: from the cache when it is fresh enough for `search`, otherwise
 * from `ask`, then stored. Only an answer with travels is stored; an error or an empty answer is asked again next time.
 * A cache that fails is skipped, never failing the search.
 */
export const cachedTimetable = async (
  search: RailTimetableSearch,
  hour: string,
  ask: () => Promise<Reply>,
  { systemType, cache = defaultCache(), now = Date.now() }: Deps & { systemType?: string } = {},
): Promise<Reply> => {
  if (!cache) return ask()
  const key = cacheKey(search, hour, systemType)

  try {
    const hit = await cache.match(key)
    if (hit) {
      const fetchedAt = Number(hit.headers.get(FETCHED_AT))
      const body = await hit.json()
      if (now - fetchedAt <= maxAgeMs(body, now)) return { status: 200, body }
    }
  } catch (error) {
    logger.warn(logNames.railApi.cache.readFailed, { error, key })
  }

  const reply = await ask()
  if (reply.status === 200 && hasTravels(reply.body)) {
    try {
      const headers = {
        "Content-Type": "application/json",
        "Cache-Control": `max-age=${LATER_MAX_AGE_MS / 1000}`,
        [FETCHED_AT]: String(now),
      }
      await cache.put(key, new Response(JSON.stringify(reply.body), { headers }))
    } catch (error) {
      logger.warn(logNames.railApi.cache.writeFailed, { error, key })
    }
  }
  return reply
}
