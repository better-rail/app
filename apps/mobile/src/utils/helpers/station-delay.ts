import type { Train } from "@/services/api"

/**
 * The train's expected delay (minutes) at `stationId`: the station's own live forecast, or the train's delay when the
 * rail API has none for it. Forecasts beat the single delay close to the station (measured December 2026). Never
 * negative: trains don't leave early, so an early forecast would only rush the rider.
 */
export const stationDelay = (train: Train, stationId: number): number => {
  const forecast = train.etaDiffTimes?.find((entry) => entry?.stationId === stationId)?.difMin
  const delay = typeof forecast === "number" && Number.isFinite(forecast) ? Math.round(forecast) : train.delay
  return Math.max(0, delay)
}

/** Whether the train has already left `stationId` by its live position. Standing there or unknown counts as false. */
export const hasPassedStation = (train: Train, stationId: number): boolean => {
  const { currentLastStation, nextStation } = train.trainPosition ?? {}
  if (!currentLastStation) return false
  const run = train.routeStations ?? []
  const currentIndex = run.findIndex((station) => station.stationId === currentLastStation)
  const stationIndex = run.findIndex((station) => station.stationId === stationId)
  if (currentIndex === -1 || stationIndex === -1) return false
  // nextStation is 0 while the train stands at currentLastStation, and missing when the API can't tell
  if (stationIndex === currentIndex) return typeof nextStation === "number" && nextStation !== 0
  return stationIndex < currentIndex
}

/** The delay to show at `stationId`: none once the train left it, since the API has no actual times. */
export const displayedStationDelay = (train: Train, stationId: number): number =>
  hasPassedStation(train, stationId) ? 0 : stationDelay(train, stationId)
