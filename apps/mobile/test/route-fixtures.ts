// Builds routes from the shared JSON fixtures in test/fixtures, which the native iOS tests read too
import type { RouteItem, Train } from "@/services/api"

export type RouteSpec = { departureTime: string; arrivalTime: string; trains: number[]; delays?: number[] }

/** A fixture's Israel wall-clock time, e.g. "2026-12-09T22:29" (parsed as local time, like the tests' `new Date(…)`) */
export const fixtureTime = (time: string) => new Date(time).getTime()

/** A fixture's yyyy-MM-dd date as the route list's date header */
export const fixtureDateHeader = (date: string) => new Date(`${date}T00:00`).toDateString()

export function fixtureRoute(spec: RouteSpec): RouteItem {
  const departureTime = fixtureTime(spec.departureTime)
  const arrivalTime = fixtureTime(spec.arrivalTime)
  const delays = spec.delays ?? []
  return {
    departureTime,
    arrivalTime,
    delay: delays[0] ?? 0,
    isExchange: spec.trains.length > 1,
    isCancelled: false,
    isMuchLonger: false,
    isMuchShorter: false,
    trains: spec.trains.map(
      (trainNumber, index) => ({ trainNumber, departureTime, arrivalTime, delay: delays[index] ?? 0 }) as Train,
    ),
  } as RouteItem
}
