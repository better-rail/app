import { searchTrain } from "./gtfs-route-api"
import { stationsObject } from "../data/stations"
import { config } from "../config"
import { RouteItem, Station } from "../types/rail"
import { RailRequestTiming, RailTimetableSearch, searchTimetableOnRailApi } from "./rail-api"
import { withGtfsFallback } from "./rail-fallback"
import { searchViaOnRailApi } from "./rail-via"
import { RIDE_LOOKUP_SHORTCUT_BUDGET_MS, shortcutChanges } from "./rail-shortcuts"
import { routeDurationInMs } from "../utils/date-utils"
import { israelDateAndHour, israelEpoch } from "../utils/israel-time"
import { stationDelaysFrom } from "../utils/station-delay"
import { LanguageCode, railApiLocales } from "../locales/i18n"
import { isEqual } from "lodash"

/**
 * The rail API's travels with the changes it misses added (requests/rail-shortcuts.ts):
 * every caller looks up a ride already chosen (live rides, auto-start), which may
 * be on one.
 *
 * Given the ride's `trains`, the extra search runs only when the rail API's own
 * answer lacks them. A live ride looks its route up every minute, and most rides
 * on those routes are on trains the rail API offers, so the two extra requests
 * would be spent on every tick for nothing. A ride on one of the added changes
 * pays for the searches one after the other, the second getting
 * what the first left of the lookup's budget (`LookupBudget`).
 */
const searchTimetableWithShortcuts = async (railSearch: RailTimetableSearch, budget: LookupBudget, trains?: number[]) => {
  const startedAt = Date.now()
  if (!trains) {
    const shortcuts = shortcutChanges(railSearch, { budgetMs: RIDE_LOOKUP_SHORTCUT_BUDGET_MS, timing: budget.timing })
    const railResult = await searchTimetableOnRailApi(railSearch, { timing: budget.timing }).catch((error) => {
      shortcuts.cancel()
      throw error
    })
    return shortcuts.addTo(railResult)
  }

  const railResult = await searchTimetableOnRailApi(railSearch, { timing: budget.timing })
  const hasRide = railResult?.result?.travels?.some((travel) =>
    isEqual(
      travel.trains.map((train) => train.trainNumber),
      trains,
    ),
  )
  if (hasRide) return railResult
  // What the main search left of the whole lookup's budget.
  const shortcutBudgetMs = Math.min(RIDE_LOOKUP_SHORTCUT_BUDGET_MS, budget.totalMs - (Date.now() - startedAt))
  if (shortcutBudgetMs <= 0) return railResult
  return shortcutChanges(railSearch, { budgetMs: shortcutBudgetMs, timing: budget.timing, trains }).addTo(railResult)
}

/** How long a lookup may take, by who waits on it. */
export type LookupBudget = {
  /** The deadlines of each rail API request. */
  timing: RailRequestTiming
  /** The whole lookup, the change-station search included. */
  totalMs: number
}

/**
 * Starting a ride (`POST /ride`): the app waits 30 seconds for it. An uncached rail API search takes up to 13
 * seconds out of the Tel Aviv stations (requests/rail-api.ts `INTERACTIVE_SEARCH_TIMING`), so each request gets 15,
 * and the change-station search, which follows the main one, only what is left of 25.
 */
export const RIDE_START_BUDGET: LookupBudget = { timing: { timeoutMs: 15_000 }, totalMs: 25_000 }

/**
 * A live ride's minute-by-minute refresh and an auto-started ride: no one waits on a screen, so a hung request is
 * given up and tried again rather than failing the refresh.
 */
export const BACKGROUND_LOOKUP_BUDGET: LookupBudget = { timing: { timeoutMs: 25_000, attemptTimeoutMs: 15_000 }, totalMs: 40_000 }

type SearchOptions = {
  viaStation?: number
  /** The trains of the ride being looked up, by number, when it is known. */
  trains?: number[]
  budget?: LookupBudget
}

/** The timetable's raw travels (the rail API's shape, which the app and its Live Activity decode) around a departure. */
export const searchTravels = async (
  originId: number,
  destinationId: number,
  departureDate: string | Date,
  options: SearchOptions = {},
) => {
  if (!originId || !destinationId) throw new Error("Missing origin / destination data")
  const budget = options.budget ?? BACKGROUND_LOOKUP_BUDGET

  // The timetable's own wall clock (the Bun server got this for free from TZ=Asia/Jerusalem).
  const { date, hour } = israelDateAndHour(departureDate instanceof Date ? departureDate.toISOString() : departureDate)

  // Both sources answer in the rail API's `{ result: { travels } }` shape, so the
  // formatting below is the same either way (see data/config.ts on the flag).
  const railSearch = {
    fromStation: originId,
    toStation: destinationId,
    date,
    hour,
    scheduleType: "ByDeparture" as const,
    // As the apps search, whatever the rider's language: the rail API caches each language apart, and only its notices differ
    languageId: "Hebrew",
  }
  const gtfs = () => searchTrain(originId, destinationId, date, hour, "ByDeparture", { viaStation: options.viaStation })
  const rail = (timing = budget.timing) =>
    options.viaStation
      ? searchViaOnRailApi(railSearch, options.viaStation, { timing })
      : searchTimetableWithShortcuts(railSearch, { ...budget, timing }, options.trains)
  const response =
    config.railDataSource === "gtfs"
      ? await gtfs()
      : await withGtfsFallback({
          date,
          rail,
          gtfs,
          failureOf: (answer) => (Array.isArray(answer?.result?.travels) ? undefined : "An answer without travels"),
        })

  if (!response?.result) {
    throw new Error("Error fetching results")
  }
  return response.result.travels
}

export class RouteApi {
  async getRoutes(
    originId: number,
    destinationId: number,
    departureDate: string | Date,
    locale: LanguageCode,
    options: SearchOptions = {},
  ): Promise<RouteItem[]> {
    const travels = await searchTravels(originId, destinationId, departureDate, options)

    // format for usage in the UI
    const formattedRoutes = travels.map((route) => {
      const trains = route.trains.map((train) => {
        const {
          orignStation,
          destinationStation,
          departureTime,
          arrivalTime,
          originPlatform,
          destPlatform,
          trainNumber,
          routeStations,
          trainPosition,
        } = train

        const stationLocale = railApiLocales[locale].toLowerCase() as keyof Station

        const stopStations = train.stopStations.map((station) => {
          const { stationId } = station
          const stationName = stationsObject[stationId][stationLocale] as string

          return {
            ...station,
            departureTime: israelEpoch(station.departureTime),
            arrivalTime: israelEpoch(station.arrivalTime),
            stationName,
          }
        })

        const lastStationId = routeStations[routeStations.length - 1].stationId

        const route = {
          delay: trainPosition?.calcDiffMinutes ?? 0,
          originStationId: orignStation,
          originStationName: stationsObject[orignStation][stationLocale] as string,
          destinationStationId: destinationStation,
          destinationStationName: stationsObject[destinationStation][stationLocale] as string,
          departureTime: israelEpoch(departureTime),
          arrivalTime: israelEpoch(arrivalTime),
          originPlatform: originPlatform,
          destinationPlatform: destPlatform,
          lastStop: stationsObject[lastStationId][stationLocale] as string,
          trainNumber,
          stopStations,
          stationDelays: stationDelaysFrom(train.etaDiffTimes),
        }

        return route
      })

      const departureTime = israelEpoch(route.departureTime)
      const arrivalTime = israelEpoch(route.arrivalTime)

      return {
        ...route,
        departureTime,
        arrivalTime,
        trains,
        delay: trains?.[0].delay ?? 0,
        duration: routeDurationInMs(departureTime, arrivalTime),
        isExchange: trains.length > 1,
      }
    })

    return formattedRoutes
  }
}
