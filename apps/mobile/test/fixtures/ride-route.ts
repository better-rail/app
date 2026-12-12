import type { RouteItem, Train } from "@/services/api"
import fixture from "./ride-route.json"

export const MINUTE = 60 * 1000

/**
 * A two-leg route with an exchange at station 2 (`ride-route.json`, shared with the Swift tests):
 * train 100: 1 -> (10, 11) -> 2
 * train 200: 2 -> (20) -> 3
 *
 * @param departureOffset milliseconds from now the route departs - pass a negative value for a route in progress
 */
export const buildRoute = (departureOffset: number): RouteItem => {
  const departureTime = Date.now() + departureOffset
  const at = (minute: number) => departureTime + minute * MINUTE

  const trains = fixture.trains.map(
    ({ departureMinute, arrivalMinute, stopStations, ...train }) =>
      ({
        ...train,
        departureTime: at(departureMinute),
        arrivalTime: at(arrivalMinute),
        stopStations: stopStations.map((stop) => ({ stationId: stop.stationId, departureTime: at(stop.departureMinute) })),
      }) as Train,
  )

  return { trains } as RouteItem
}
