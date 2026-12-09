import { addDays, closestTo, differenceInMinutes } from "date-fns"
import type { RouteItem } from "@/services/api"
import type { RouteApi, RouteSearchResponse } from "@/services/api/route-api"
import { formatDateForAPI } from "@/utils/helpers/date-helpers"

export type ResultType = "normal" | "different-date" | "different-hour"

export interface RouteSearchResult {
  routes: RouteItem[]
  requestedTime: number
  // The timetable's service day can also include departures before 02:00 the following day.
  resolvedTime: number
  resultType: ResultType
  /** The open stations' trains for the hours the asked stations have none, listed with them apart */
  alternative?: RouteSearchResponse["alternative"]
}

/** An empty timetable is an expected outcome; request failures must remain errors. */
export class RoutesNotFoundError extends Error {
  constructor() {
    super("Not found")
    this.name = "RoutesNotFoundError"
    Object.setPrototypeOf(this, RoutesNotFoundError.prototype)
  }
}

export async function searchRoutes(
  api: Pick<RouteApi, "searchRoutes">,
  originId: string,
  destinationId: string,
  requestedTime: number,
): Promise<RouteSearchResult> {
  // Recheck the requested day on every refresh in case its timetable has recovered.
  for (let dayOffset = 0; dayOffset < 4; dayOffset++) {
    const resolvedTime = addDays(requestedTime, dayOffset).getTime()
    const [date, hour] = formatDateForAPI(resolvedTime)
    const { routes, alternative } = await api.searchRoutes(originId, destinationId, date, hour)
    if (routes.length === 0) continue

    let resultType: ResultType = "normal"
    if (dayOffset > 0) {
      resultType = "different-date"
    } else {
      // A train from the open station at the asked hour is a train at that hour: its card says where it leaves from
      const closestDeparture = closestTo(
        requestedTime,
        [...routes, ...(alternative?.routes ?? [])].map((route) => route.departureTime),
      )
      if (closestDeparture && Math.abs(differenceInMinutes(closestDeparture, requestedTime)) >= 90) {
        resultType = "different-hour"
      }
    }

    return { routes, requestedTime, resolvedTime, resultType, ...(alternative ? { alternative } : {}) }
  }

  throw new RoutesNotFoundError()
}
