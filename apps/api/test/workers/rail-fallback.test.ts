import { SELF, env } from "cloudflare:test"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"

import { config } from "../../src/config"
import { getActiveFeed, invalidateActiveFeedCache } from "../../src/db"
import { addDays } from "../../src/utils/gtfs-time"
import { invalidateDayCacheForFeed, loadDayTrips } from "../../src/requests/gtfs-route-api"
import { FAILURES_TO_BE_DOWN, RETRY_AFTER_MS, forgetOutage, isDown, readOutage } from "../../src/requests/rail-outage"
import { searchTravels } from "../../src/requests/route-api"
import { withGtfsFallback } from "../../src/requests/rail-fallback"
import { cacheKey } from "../../src/requests/rail-cache"
import { deleteShared, edgeCache } from "../../src/utils/edge-cache"
import { israelServiceClock, makeFeed, naiveIso, seedFeed } from "./helpers"

const GTFS_TRAIN = 100
const RAIL_TRAIN = 999
const { serviceDate } = israelServiceClock()
const refused = () => new Response("<html>Forbidden</html>", { status: 403 })
const railAnswer = () => {
  const times = { departureTime: naiveIso(serviceDate, 9 * 3600), arrivalTime: naiveIso(serviceDate, 10 * 3600) }
  const train = {
    trainNumber: RAIL_TRAIN,
    orignStation: 3700,
    destinationStation: 3500,
    stopStations: [],
    routeStations: [],
    ...times,
  }
  return Response.json({ result: { travels: [{ ...times, freeSeats: 0, travelMessages: [], trains: [train] }] } })
}

let upstream: () => Response
let asked = 0
const realFetch = globalThis.fetch

beforeEach(async () => {
  vi.useFakeTimers({ toFake: ["Date"] })
  vi.spyOn(config, "railDataSource", "get").mockReturnValue("rail")
  vi.spyOn(config, "railUrl", "get").mockReturnValue("https://rail.test")
  vi.spyOn(config, "railApiKey", "get").mockReturnValue("key")
  forgetOutage()
  await deleteShared("rail-outage")
  // An earlier test's answer would stand in for the API.
  const asked3500 = { fromStation: 3700, toStation: 3500, date: serviceDate, hour: "07:00", languageId: "Hebrew" }
  await edgeCache()!.delete(cacheKey({ ...asked3500, scheduleType: "ByDeparture" }, "12:00"))
  asked = 0
  upstream = refused
  globalThis.fetch = (async () => {
    asked++
    return upstream()
  }) as typeof fetch
  await seedFeed(makeFeed({ departureOffsetSec: 8 * 3600, serviceDate }))
  invalidateActiveFeedCache()
})

afterEach(() => {
  globalThis.fetch = realFetch
  vi.restoreAllMocks()
  vi.useRealTimers()
})

const search = async (date = serviceDate, toStation = 3500) => {
  const response = await SELF.fetch("https://api.test/api/v1/rail-api/rjpa/api/v1/timetable/searchTrainForMobile", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ fromStation: 3700, toStation, date, hour: "07:00", scheduleType: "ByDeparture" }),
  })
  const body = (await response.json()) as any
  return {
    status: response.status,
    trains: body.result?.travels?.map((travel: any) => travel.trains[0].trainNumber),
    source: body.result?.source,
  }
}

const waitForRetry = () => vi.setSystemTime(Date.now() + RETRY_AFTER_MS + 1)
const goDown = async () => {
  while (!isDown(await readOutage())) await search()
}

describe("a failing rail API", () => {
  it("is replaced by GTFS and, once down, skipped by every isolate until one search a minute finds it back", async () => {
    const fromGtfs = { status: 200, trains: [GTFS_TRAIN], source: "gtfs" }
    expect(await search()).toEqual(fromGtfs)
    await goDown()

    asked = 0
    forgetOutage() // a new isolate
    expect(await search()).toEqual(fromGtfs)
    expect(asked).toBe(0)

    waitForRetry()
    expect(await search()).toEqual(fromGtfs)
    expect(await search()).toEqual(fromGtfs)
    expect(asked).toBe(1)

    upstream = railAnswer
    waitForRetry()
    expect(await search()).toEqual(fromGtfs)
    expect(await search()).toEqual({ status: 200, trains: [RAIL_TRAIN] })
  })

  it("is tried again by one of an isolate's searches, however many come in at once", async () => {
    await goDown()
    waitForRetry()
    asked = 0
    const rail = vi.fn(async () => "rail")
    const searchOnce = () => withGtfsFallback({ date: serviceDate, rail, gtfs: async () => "gtfs", failureOf: () => undefined })
    expect(await Promise.all(Array.from({ length: 8 }, searchOnce))).toEqual(Array(8).fill("gtfs"))
    expect(asked).toBe(1)
    expect(rail).not.toHaveBeenCalled()
  })

  it("isn't down after failures with an answer in between", async () => {
    for (let i = 0; i < FAILURES_TO_BE_DOWN; i++) {
      upstream = refused
      await search(serviceDate, 2300)
      upstream = railAnswer
      // Another day, which isn't cached.
      await search(addDays(serviceDate, i + 1), 2300)
    }
    upstream = refused
    asked = 0
    await search(serviceDate, 2300)
    expect(asked).toBeGreaterThan(0)
  })

  it("isn't down when only some searches fail and it still answers the check", async () => {
    globalThis.fetch = (async (_url: string, init: RequestInit) => {
      const { toStation } = JSON.parse(String(init.body))
      return toStation === 2300 ? railAnswer() : refused()
    }) as typeof fetch
    for (let i = 0; i < FAILURES_TO_BE_DOWN; i++) expect((await search()).source).toBe("gtfs")
    expect(await readOutage()).toBeUndefined()
  })

  it("counts as failing when it answers a change-station lookup without travels", async () => {
    upstream = () => Response.json({ result: null })
    await searchTravels(3700, 3500, naiveIso(serviceDate, 8 * 3600), "he", { viaStation: 2300 })
    expect((await readOutage())?.failures).toBe(1)
  })

  it("fails a date the feed doesn't cover instead of showing a day without trains", async () => {
    const pastTheFeed = addDays(serviceDate, 30)
    expect((await search(pastTheFeed)).status).toBe(502)
    await goDown()
    expect((await search(pastTheFeed)).status).toBe(502)
  })
})

it("reads a day of the feed from D1 once for all of a data centre's isolates", async () => {
  const { feedId } = (await getActiveFeed())!
  const trips = await loadDayTrips(feedId, serviceDate)
  invalidateDayCacheForFeed("another feed") // what a new isolate has
  await env.DB.prepare("DELETE FROM stop_times").run()
  expect(await loadDayTrips(feedId, serviceDate)).toEqual(trips)
  expect(trips.size).toBeGreaterThan(0)
})
