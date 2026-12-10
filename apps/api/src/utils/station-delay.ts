import type { RouteItem, RouteTrain } from "../types/rail"
import type { Train } from "../types/rail-response"

/** The rail API's `etaDiffTimes` by station id, rounded to whole minutes. */
export const stationDelaysFrom = (etaDiffTimes: Train["etaDiffTimes"]): Record<number, number> => {
  const delays: Record<number, number> = {}
  for (const entry of Array.isArray(etaDiffTimes) ? etaDiffTimes : []) {
    if (typeof entry?.difMin === "number" && Number.isFinite(entry.difMin)) delays[entry.stationId] = Math.round(entry.difMin)
  }
  return delays
}

/** The route with its forecasts dropped, for rides from apps that don't count down with them. */
export const withoutStationForecasts = (route: RouteItem): RouteItem => ({
  ...route,
  trains: route.trains.map(({ stationDelays: _, ...train }) => train),
})

/**
 * The train's expected delay (minutes) at `stationId`: the station's own live forecast, or the train's delay when the
 * rail API has none for it (apps/mobile station-delay.ts). Never negative: trains don't leave early.
 * Without forecasts (pre-v3 rides) it's the train's delay as is, as those apps had it.
 */
export const stationDelay = (train: Pick<RouteTrain, "delay" | "stationDelays">, stationId: number) =>
  train.stationDelays ? Math.max(0, train.stationDelays[stationId] ?? train.delay) : train.delay

/** The delay at the train's boarding station, for times counted to its departure. */
export const departureDelay = (train: RouteTrain) => stationDelay(train, train.originStationId)

/** The delay at the train's alighting station, for times counted to its arrival. */
export const arrivalDelay = (train: RouteTrain) => stationDelay(train, train.destinationStationId)
