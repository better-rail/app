import { describe, expect, test } from "bun:test"
import type { RouteItem } from "@/services/api"
import { searchRoutes } from "./search-routes"

const at = (day: number, hour: number, minute = 0) => new Date(2026, 11, day, hour, minute).getTime()

const route = (departureTime: number, arrivalTime: number, trainNumber: number, delay = 0) =>
  ({ departureTime, arrivalTime, delay, trains: [{ trainNumber, delay }] }) as unknown as RouteItem

const timetables: Record<string, RouteItem[]> = {
  "2026-12-09": [route(at(9, 22, 29), at(9, 23, 27), 184), route(at(9, 23, 41), at(10, 1, 27), 780)],
  "2026-12-10": [route(at(10, 0, 28), at(10, 1, 27), 2), route(at(10, 5, 29), at(10, 6, 27), 102)],
}

const api = (failing: string[] = []) => ({
  getRoutes: async (_from: string, _to: string, date: string) => {
    if (failing.includes(date)) throw new Error("down")
    return timetables[date] ?? []
  },
})

const trainNumbers = (routes: RouteItem[]) => routes.map((r) => r.trains[0].trainNumber)

describe("searchRoutes after midnight", () => {
  test("keeps the previous evening's trains that are still on their way", async () => {
    const result = await searchRoutes(api(), "3700", "2300", at(10, 0, 30))
    expect(trainNumbers(result.routes)).toEqual([780, 2, 102])
  })

  test("counts the delay, and drops them once arrived", async () => {
    timetables["2026-12-09"][1] = route(at(9, 23, 41), at(10, 1, 27), 780, 20)
    expect(trainNumbers((await searchRoutes(api(), "3700", "2300", at(10, 1, 40))).routes)).toEqual([780, 2, 102])
    expect(trainNumbers((await searchRoutes(api(), "3700", "2300", at(10, 1, 50))).routes)).toEqual([2, 102])
  })

  test("a failed previous-day request doesn't fail the search", async () => {
    const result = await searchRoutes(api(["2026-12-09"]), "3700", "2300", at(10, 0, 30))
    expect(trainNumbers(result.routes)).toEqual([2, 102])
  })
})
