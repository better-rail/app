import { Ride } from "../types/ride"
import { LookupBudget, RouteApi } from "./route-api"
import { logNames, logger } from "../logs"
import { getSelectedRide } from "../utils/ride-utils"
import { withoutStationForecasts } from "../utils/station-delay"

/** `budget` by who waits on the lookup: route-api.ts `RIDE_START_BUDGET` or `BACKGROUND_LOOKUP_BUDGET` (the default). */
export const getRouteForRide = async (ride: Ride, budget?: LookupBudget) => {
  try {
    const routeApi = new RouteApi()
    const routes = await routeApi.getRoutes(ride.originId, ride.destinationId, ride.departureDate, ride.locale, {
      viaStation: ride.viaStationId,
      trains: ride.trains,
      budget,
    })
    const selected = getSelectedRide(routes, ride)
    if (!selected) {
      throw new Error("Didn't find the requested route in response")
    }

    logger.info(logNames.routeApi.getRoutes.success, {
      date: ride.departureDate,
      trains: ride.trains,
      rideId: ride.rideId,
    })
    return ride.stationForecasts ? selected : withoutStationForecasts(selected)
  } catch (error) {
    logger.error(logNames.routeApi.getRoutes.failed, {
      error,
      date: ride.departureDate,
      origin: ride.originId,
      destination: ride.destinationId,
      trains: ride.trains,
      rideId: ride.rideId,
    })

    return null
  }
}
