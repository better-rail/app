import { queryOptions } from "@tanstack/react-query"
import { createServerFn } from "@tanstack/react-start"
import { getRequestHeader } from "@tanstack/react-start/server"
import { getStationById } from "@/data/stations"
import type { StationBuses } from "@/lib/buses"
import { resolveApiBase } from "./api-base"

/**
 * The buses leaving a train station's stops in the 30 minutes from a time: the Better Rail server's
 * `/stations/:id/buses` (Israel Railways' onward-transport data), asked through a server function like the timetable.
 */

type BusesSearch = { stationId: string; /** Epoch ms: the train's arrival */ time: number; locale: "he" | "en" }

const REQUEST_TIMEOUT_MS = 10_000
export const BUSES_REFETCH_INTERVAL_MS = 60_000
/** The server keeps an answer for 30 seconds */
const BUSES_STALE_MS = 30_000

function validate(input: unknown): BusesSearch {
  const data = (input ?? {}) as Partial<BusesSearch>
  const stationId = String(data.stationId ?? "")
  const time = Number(data.time)
  if (!getStationById(stationId)) throw new Error("Unknown station")
  if (!Number.isFinite(time) || time <= 0) throw new Error("Invalid time")
  return { stationId, time: Math.round(time), locale: data.locale === "en" ? "en" : "he" }
}

/** `resolveApiBase` names the rail API's mount; the buses live beside it. */
export const busesUrl = (railApiBase: string, search: BusesSearch): string =>
  `${railApiBase.replace(/\/rail-api\/?$/, "")}/stations/${search.stationId}/buses?time=${search.time}&locale=${search.locale}`

/**
 * Null when the server can't say: it failed, timed out, or doesn't have the endpoint yet (an API deployed before it).
 * The buses are an extra on the page, so their absence hides them rather than failing anything.
 */
export async function fetchStationBuses(
  search: BusesSearch,
  host?: string | null,
  fetcher: typeof fetch = fetch,
): Promise<StationBuses | null> {
  try {
    const response = await fetcher(busesUrl(await resolveApiBase(host), search), {
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      headers: { Accept: "application/json", "User-Agent": "better-rail-web/1.0 (+https://better-rail.co.il)" },
    })
    if (!response.ok) return null
    const body = (await response.json()) as Partial<StationBuses> | null
    if (!body || !Array.isArray(body.stops) || !Array.isArray(body.departures)) return null
    return { stationId: Number(body.stationId), time: Number(body.time), stops: body.stops, departures: body.departures }
  } catch {
    return null
  }
}

export const findStationBuses = createServerFn({ method: "POST" })
  .validator(validate)
  .handler(({ data }) => fetchStationBuses(data, getRequestHeader("host")))

/** Asked again every minute while shown: buses move by the minute. Only ever fetched in the browser. */
export function stationBusesQueryOptions(search: BusesSearch) {
  return queryOptions({
    queryKey: ["stationBuses", search.stationId, search.time, search.locale],
    queryFn: () => findStationBuses({ data: search }),
    staleTime: BUSES_STALE_MS,
    gcTime: 5 * 60_000,
    retry: 0,
  })
}
