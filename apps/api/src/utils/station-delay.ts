import type { RouteTrain } from "../types/rail"
import type { Train } from "../types/rail-response"

/** The rail API's `etaDiffTimes` by station id, rounded to whole minutes. */
export const stationDelaysFrom = (etaDiffTimes: Train["etaDiffTimes"]): Record<number, number> => {
  const delays: Record<number, number> = {}
  for (const entry of Array.isArray(etaDiffTimes) ? etaDiffTimes : []) {
    if (typeof entry?.difMin === "number" && Number.isFinite(entry.difMin)) delays[entry.stationId] = Math.round(entry.difMin)
  }
  return delays
}

/**
 * The train's expected delay (minutes) at `stationId`: the station's own live forecast, or the train's delay when the
 * rail API has none for it (apps/mobile station-delay.ts). Never negative: trains don't leave early.
 */
export const stationDelay = (train: Pick<RouteTrain, "delay" | "stationDelays">, stationId: number) =>
  Math.max(0, train.stationDelays?.[stationId] ?? train.delay)

/** The delay at the train's boarding station, for times counted to its departure. */
export const departureDelay = (train: RouteTrain) => stationDelay(train, train.originStationId)

/** The delay at the train's alighting station, for times counted to its arrival. */
export const arrivalDelay = (train: RouteTrain) => stationDelay(train, train.destinationStationId)
