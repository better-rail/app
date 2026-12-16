import { afterEach, beforeEach, describe, expect, mock, test } from "bun:test"
import { LATER_MAX_AGE_MS, SOON_MAX_AGE_MS, cachedTimetable, maxAgeMs } from "../../src/requests/rail-cache"
import { searchTimetableOnRailApi } from "../../src/requests/rail-api"
import { israelEpoch } from "../../src/utils/israel-time"
import type { RailTimetableSearch } from "../../src/requests/rail-api"

const search: RailTimetableSearch = {
  fromStation: 4900,
  toStation: 2800,
  date: "2026-12-23",
  hour: "12:00",
  scheduleType: "ByDeparture",
  languageId: "Hebrew",
}

const answer = { result: { travels: [{ departureTime: "2026-12-23T12:10:00", arrivalTime: "2026-12-23T13:00:00", trains: [] }] } }

/** An in-memory stand-in for a data centre's cache. */
const memoryCache = () => {
  const store = new Map<string, Response>()
  const cache = {
    match: async (key: string) => store.get(key)?.clone(),
    put: async (key: string, response: Response) => void store.set(key, response),
  } as unknown as Cache
  return { store, cache }
}

const at = (time: string) => israelEpoch(`2026-12-23T${time}:00`)

test("an answer with no train leaving within 45 minutes may be two hours old", () => {
  expect(maxAgeMs(answer, at("11:20"))).toBe(LATER_MAX_AGE_MS)
  expect(maxAgeMs(answer, at("08:00"))).toBe(LATER_MAX_AGE_MS)
  // Every train has arrived.
  expect(maxAgeMs(answer, at("13:05"))).toBe(LATER_MAX_AGE_MS)
})

test("an answer with a train leaving within 45 minutes, or on its way, must be about a minute old", () => {
  expect(maxAgeMs(answer, at("11:30"))).toBe(SOON_MAX_AGE_MS)
  // Left at 12:10 by the timetable, maybe late: still to catch until it arrives.
  expect(maxAgeMs(answer, at("12:30"))).toBe(SOON_MAX_AGE_MS)
  expect(maxAgeMs({ result: { travels: [{ departureTime: "soon", arrivalTime: "later" }] } }, at("08:00"))).toBe(SOON_MAX_AGE_MS)
  expect(maxAgeMs({ error: "no result" }, at("08:00"))).toBe(SOON_MAX_AGE_MS)
})

test("an answer fresh enough is served from the cache", async () => {
  const { cache } = memoryCache()
  const ask = mock(async () => ({ status: 200, body: answer }))
  await cachedTimetable(search, "12:00", ask, { cache, now: at("08:00") })
  const reply = await cachedTimetable(search, "12:00", ask, { cache, now: at("09:30") })
  expect(ask).toHaveBeenCalledTimes(1)
  expect(reply).toEqual({ status: 200, body: answer })
})

test("whatever the hour searched, an answer is too old once its trains are about to leave", async () => {
  const { cache } = memoryCache()
  const ask = mock(async () => ({ status: 200, body: answer }))
  await cachedTimetable(search, "12:00", ask, { cache, now: at("11:20") })
  // 50 minutes before its train, the answer may be old.
  await cachedTimetable(search, "12:00", ask, { cache, now: at("11:22") })
  expect(ask).toHaveBeenCalledTimes(1)
  // 40 minutes before it, ten minutes is too old, even for a search for the evening.
  await cachedTimetable({ ...search, hour: "20:00" }, "12:00", ask, { cache, now: at("11:30") })
  expect(ask).toHaveBeenCalledTimes(2)
})

test("answers differ by pair, date, hour sent and language", async () => {
  const { cache, store } = memoryCache()
  const ask = async () => ({ status: 200, body: answer })
  const now = at("08:00")
  await cachedTimetable(search, "12:00", ask, { cache, now })
  await cachedTimetable({ ...search, toStation: 3700 }, "12:00", ask, { cache, now })
  await cachedTimetable(search, "01:30", ask, { cache, now })
  await cachedTimetable({ ...search, languageId: "English" }, "12:00", ask, { cache, now })
  expect(store.size).toBe(4)
})

test("an error or an empty answer is not stored", async () => {
  const { cache, store } = memoryCache()
  const now = at("08:00")
  await cachedTimetable(search, "12:00", async () => ({ status: 504, body: { error: "timeout" } }), { cache, now })
  await cachedTimetable(search, "12:00", async () => ({ status: 200, body: { result: { travels: [] } } }), { cache, now })
  expect(store.size).toBe(0)
})

test("a cache that fails is skipped", async () => {
  const cache = {
    match: async () => {
      throw new Error("cache down")
    },
    put: async () => {
      throw new Error("cache down")
    },
  } as unknown as Cache
  const reply = await cachedTimetable(search, "12:00", async () => ({ status: 200, body: answer }), { cache, now: at("08:00") })
  expect(reply).toEqual({ status: 200, body: answer })
})

describe("searches", () => {
  const realFetch = globalThis.fetch
  const realCaches = (globalThis as any).caches
  let upstream = 0

  beforeEach(() => {
    upstream = 0
    process.env.RAIL_URL = "https://rail-api.rail.co.il"
    process.env.RAIL_API_KEY = "key"
    ;(globalThis as any).caches = { default: memoryCache().cache }
    globalThis.fetch = mock(async () => {
      upstream++
      return Response.json(answer)
    }) as typeof fetch
  })

  afterEach(() => {
    globalThis.fetch = realFetch
    ;(globalThis as any).caches = realCaches
  })

  test("a ride lookup always asks the rail API, for the delay", async () => {
    await searchTimetableOnRailApi(search)
    await searchTimetableOnRailApi(search)
    expect(upstream).toBe(2)
  })

  test("a search someone waits on is answered from the cache", async () => {
    const later = { ...search, date: "2099-01-01" }
    const travel = answer.result.travels[0]
    const laterAnswer = {
      result: {
        travels: ["12:10", "22:10"].map((time) => ({ ...travel, departureTime: `2099-01-01T${time}:00` })),
      },
    }
    globalThis.fetch = mock(async () => {
      upstream++
      return Response.json(laterAnswer)
    }) as typeof fetch
    await searchTimetableOnRailApi(later, { cached: true })
    await searchTimetableOnRailApi({ ...later, hour: "18:00" }, { cached: true })
    expect(upstream).toBe(1)
  })
})
