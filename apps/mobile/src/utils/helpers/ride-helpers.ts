import { addMinutes, differenceInSeconds } from "date-fns"
import { isEqual } from "lodash"
import type { RideStatus } from "@/hooks/use-ride-progress"
import type { RouteItem, Train } from "@/services/api"
import { arrivalDelay, departureDelay, stationDelay } from "./station-delay"

// Whether two routes are the same trip: departure time, first train and final destination
export function isSameRoute(a: RouteItem | undefined, b: RouteItem) {
  if (!a) return false
  return (
    a.departureTime === b.departureTime &&
    a.trains[0].trainNumber === b.trains[0].trainNumber &&
    a.trains[a.trains.length - 1].destinationStationId === b.trains[b.trains.length - 1].destinationStationId
  )
}

// Whether a route rides the same physical trains as the ride, even if it boards or leaves them at other stations.
// Train numbers repeat daily, so the first trains' times must also overlap.
export function isOnRideTrains(ride: RouteItem | undefined, route: RouteItem) {
  if (!ride) return false
  const [a, b] = [ride.trains[0], route.trains[0]]
  return (
    ride.trains.map((train) => train.trainNumber).join() === route.trains.map((train) => train.trainNumber).join() &&
    a.departureTime <= b.arrivalTime &&
    b.departureTime <= a.arrivalTime
  )
}

/**
 * Find the closest station to the current time.
 */
export function findClosestStationInRoute(route: RouteItem, now: number = Date.now()) {
  for (let train of route.trains) {
    // Each station by its own forecast, like the server's pushes
    const departureTime = addMinutes(train.departureTime, departureDelay(train))
    const arrivalTime = addMinutes(train.arrivalTime, arrivalDelay(train))

    if (addMinutes(departureTime, 1).getTime() > now) {
      return train.originStationId
    } else {
      for (let station of train.stopStations) {
        if (addMinutes(station.departureTime, stationDelay(train, station.stationId) + 1).getTime() > now) {
          return station.stationId
        }
      }
    }

    if (arrivalTime.getTime() > now) {
      return train.destinationStationId
    }
  }

  // the ride has ended - fall back to the final destination
  return route.trains[route.trains.length - 1].destinationStationId
}

/// Get the train which includes the provided stop station
export function getTrainFromStationId(route: RouteItem, stationId: number): Train | undefined {
  // lookup for the station in the stop stations list
  const train = route.trains.find((train) => {
    return !!train.stopStations.find((s) => s.stationId === stationId)
  })

  if (train) return train

  // not in the stop stations? it's probably the origin / destination station!
  return (
    route.trains.find((t) => t.originStationId === stationId) || route.trains.find((t) => t.destinationStationId === stationId)
  )
}

export function getPreviousTrainFromStationId(route: RouteItem, stationId: number): Train | null {
  // the current station train
  const train = getTrainFromStationId(route, stationId)
  if (!train) return null
  const trainIndex = route.trains.findIndex((current) => current.trainNumber === train.trainNumber)

  if (trainIndex < 1) return null
  else return route.trains[trainIndex - 1]
}

/**
 * The index of the train the rider is on, or should board next: the first train that hasn't
 * reached its destination yet (delay included). Once a leg arrives at the change station,
 * the next leg becomes the current one. Falls back to the last train once the route is over.
 */
export function getCurrentTrainIndex(route: RouteItem, now: number = Date.now()): number {
  const index = route.trains.findIndex((train) => addMinutes(train.arrivalTime, arrivalDelay(train)).getTime() > now)
  return index === -1 ? route.trains.length - 1 : index
}

export function getSelectedRide(routes: RouteItem[], rideTrainNumbers: number[]) {
  return routes.find((route) =>
    isEqual(
      route.trains.map((train) => train.trainNumber),
      rideTrainNumbers,
    ),
  )
}

/**
 * The route on these trains, carrying the rider's chosen transfer station: the API doesn't echo it, and without it a
 * refetch falls back to the default transfer station of the same trains.
 */
export function getRideOnTrains(routes: RouteItem[], rideTrainNumbers: number[], viaStationId?: number) {
  const route = getSelectedRide(routes, rideTrainNumbers)
  if (!route || !viaStationId) return route
  return { ...route, viaStationId: String(viaStationId) }
}

export function getRideStatus(
  route: RouteItem,
  train: Train | undefined,
  nextStationId: number,
  delay: number = train?.delay ?? 0,
  now: number = Date.now(),
): RideStatus {
  // the station isn't part of any train in this route - we can't tell where the ride is
  if (!train) return "loading"

  if (train.originStationId === nextStationId) {
    if (route.trains[0].originStationId == train.originStationId) {
      return "waitForTrain"
    }

    const previousTrain = getPreviousTrainFromStationId(route, nextStationId)
    if (previousTrain) {
      // Each train by its own forecast at the change station, whatever delay the countdown uses
      const arrivalTimeToExchangeStation = addMinutes(previousTrain.arrivalTime, arrivalDelay(previousTrain))
      const timeToExchange = differenceInSeconds(arrivalTimeToExchangeStation, now)

      if (timeToExchange <= 0) {
        return getRideStatus(route, previousTrain, nextStationId, arrivalDelay(previousTrain), now)
      }
    }
  }

  if (train.destinationStationId === nextStationId) {
    const nextTrain = getTrainFromStationId(route, nextStationId)
    const arrivalTime = addMinutes(train.arrivalTime, delay)
    const timeToArrival = differenceInSeconds(arrivalTime, now)

    if (nextTrain && addMinutes(nextTrain.departureTime, departureDelay(nextTrain)).getTime() >= now) {
      return "inExchange"
    } else if (timeToArrival >= 0 || train.trainNumber !== route.trains[route.trains.length - 1].trainNumber) {
      // Only the final leg arrives: once the onward train departs, the rider is on it
      return "inTransit"
    } else {
      return "arrived"
    }
  }

  return "inTransit"
}

/** How long after its arrival (with the delay it last had) a ride counts as over, in case the delay grew since */
const RIDE_OVER_AFTER_MS = 60 * 60 * 1000

/** Whether a ride on this route has surely arrived by `now` */
export const isRideOver = (route: Pick<RouteItem, "arrivalTime" | "trains">, now = Date.now()) => {
  const last = route.trains[route.trains.length - 1]
  const delay = last ? arrivalDelay(last) : 0
  return now >= addMinutes(route.arrivalTime, delay).getTime() + RIDE_OVER_AFTER_MS
}
