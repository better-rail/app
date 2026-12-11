import { describe, expect, test } from "bun:test"
import { getRouteListWarning } from "@/screens/route-list/route-list-query"
import fixture from "../../../test/fixtures/route-search.json"
import { fixtureRoute, fixtureTime, type RouteSpec } from "../../../test/route-fixtures"
import { RoutesNotFoundError, searchRoutes, type ResultType } from "./search-routes"

const timetables = fixture.timetables as Record<string, Record<string, RouteSpec[]>>

function asResultType<T extends ResultType>(value: string, allowed: readonly T[]): T {
  if (!(allowed as readonly string[]).includes(value)) throw new Error(`Invalid result type ${value}`)
  return value as T
}

const api = (timetable: string, failing: string[] = []) => ({
  getRoutes: async (_from: string, _to: string, date: string) => {
    if (failing.includes(date)) throw new Error("down")
    return (timetables[timetable][date] ?? []).map(fixtureRoute)
  },
})

// Shared with the native iOS tests (RouteSearchTests.swift)
describe("searchRoutes", () => {
  for (const { name, timetable, requestedTime, failingDates, expected } of fixture.cases) {
    test(name, async () => {
      const search = searchRoutes(api(timetable, failingDates), "3700", "2300", fixtureTime(requestedTime))
      if ("error" in expected) {
        if (expected.error === "not-found") await expect(search).rejects.toBeInstanceOf(RoutesNotFoundError)
        else await expect(search).rejects.toThrow("down")
        return
      }
      const result = await search
      expect(result.routes.map((route) => route.trains[0].trainNumber)).toEqual(expected.trainNumbers)
      expect(result.requestedTime).toBe(fixtureTime(requestedTime))
      expect(result.resolvedTime).toBe(fixtureTime(expected.resolvedTime))
      expect(result.resultType).toBe(asResultType(expected.resultType, ["normal", "different-date", "different-hour"]))
      const warning = expected.warning && {
        requestedTime: fixtureTime(expected.warning.requestedTime),
        routesDate: fixtureTime(expected.warning.routesDate),
        warningType: asResultType(expected.warning.warningType, ["different-date", "different-hour"]),
      }
      expect(getRouteListWarning([result])).toEqual(warning ?? undefined)
    })
  }
})
