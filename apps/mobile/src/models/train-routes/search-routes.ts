import { addDays, closestTo, differenceInMinutes, getHours, startOfDay, subDays } from "date-fns"
import type { RouteItem } from "@/services/api"
import type { RouteApi } from "@/services/api/route-api"
import { formatDateForAPI } from "@/utils/helpers/date-helpers"

export type ResultType = "normal" | "different-date" | "different-hour"

export interface RouteSearchResult {
  routes: RouteItem[]
  requestedTime: number
  // The timetable's service day can also include departures before 02:00 the following day.
  resolvedTime: number
  resultType: ResultType
}

/** An empty timetable is an expected outcome; request failures must remain errors. */
export class RoutesNotFoundError extends Error {
  constructor() {
    super("Not found")
    this.name = "RoutesNotFoundError"
    Object.setPrototypeOf(this, RoutesNotFoundError.prototype)
  }
}

// Until this hour, a train that left the evening before can still be on its way
const PREVIOUS_EVENING_UNTIL_HOUR = 4

/** The previous day's trains still on their way at `requestedTime`. Never fails the search: they are only a bonus. */
async function previousEveningRoutes(
  api: Pick<RouteApi, "getRoutes">,
  originId: string,
  destinationId: string,
  requestedTime: number,
): Promise<RouteItem[]> {
  if (getHours(requestedTime) >= PREVIOUS_EVENING_UNTIL_HOUR) return []
  const dayStart = startOfDay(requestedTime).getTime()
  const [date] = formatDateForAPI(subDays(dayStart, 1).getTime())
  try {
    // The timetable API lists the whole day for any hour, and noon is the one it has most likely cached
    const routes = await api.getRoutes(originId, destinationId, date, "12:00")
    return routes.filter(
      (route) => route.departureTime < dayStart && route.arrivalTime + (route.trains.at(-1)?.delay ?? 0) * 60_000 > requestedTime,
    )
  } catch {
    return []
  }
}

export async function searchRoutes(
  api: Pick<RouteApi, "getRoutes">,
  originId: string,
  destinationId: string,
  requestedTime: number,
): Promise<RouteSearchResult> {
  // The API lists trains by departure day, so a search just after midnight would lose the one the rider is on
  const previousEvening = previousEveningRoutes(api, originId, destinationId, requestedTime)

  // Recheck the requested day on every refresh in case its timetable has recovered.
  for (let dayOffset = 0; dayOffset < 4; dayOffset++) {
    const resolvedTime = addDays(requestedTime, dayOffset).getTime()
    const [date, hour] = formatDateForAPI(resolvedTime)
    const routes = await api.getRoutes(originId, destinationId, date, hour)
    if (routes.length === 0) continue

    let resultType: ResultType = "normal"
    if (dayOffset > 0) {
      resultType = "different-date"
    } else {
      const closestDeparture = closestTo(
        requestedTime,
        routes.map((route) => route.departureTime),
      )
      if (closestDeparture && Math.abs(differenceInMinutes(closestDeparture, requestedTime)) >= 90) {
        resultType = "different-hour"
      }
    }

    const stillRunning = dayOffset === 0 ? await previousEvening : []
    return { routes: [...stillRunning, ...routes], requestedTime, resolvedTime, resultType }
  }

  throw new RoutesNotFoundError()
}
