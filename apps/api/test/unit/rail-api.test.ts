import { afterEach, beforeEach, expect, mock, test } from "bun:test"
import {
  RAIL_API_USER_AGENT,
  cacheFriendlyHour,
  railApiFetch,
  searchTimetableOnRailApi,
  timingLeft,
  withStartFromIndex,
} from "../../src/requests/rail-api"
import { isRelayedHost } from "../../src/utils/egress"

const realFetch = globalThis.fetch
let calls: { url: string; init: RequestInit }[] = []

beforeEach(() => {
  calls = []
  process.env.RAIL_URL = "https://rail-api.rail.co.il"
  process.env.RAIL_API_KEY = "key"
  process.env.SIRI_URL = "https://moran.mot.gov.il/Channels/HTTPChannel/SmQuery/2.8"
  delete process.env.EGRESS_PROXY_URL
  delete process.env.EGRESS_PROXY_RELAY_RAIL
  globalThis.fetch = mock(async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} })
    return Response.json({ ok: true })
  }) as typeof fetch
})

afterEach(() => {
  globalThis.fetch = realFetch
})

test("rail API requests carry a User-Agent and the subscription key (rail.co.il's WAF rejects a request without one)", async () => {
  await railApiFetch("/common/api/v1/railupdates/?LanguageId=Hebrew")
  expect(calls).toHaveLength(1)
  expect(calls[0].url).toBe("https://rail-api.rail.co.il/common/api/v1/railupdates/?LanguageId=Hebrew")
  const headers = calls[0].init.headers as Record<string, string>
  expect(headers["User-Agent"]).toBe(RAIL_API_USER_AGENT)
  expect(headers["Ocp-Apim-Subscription-Key"]).toBe("key")
})

test("only the SIRI host is relayed through the egress proxy unless the rail relay is switched on", () => {
  expect(isRelayedHost("https://moran.mot.gov.il/Channels/HTTPChannel/SmQuery/2.8/json?Key=x")).toBe(true)
  expect(isRelayedHost("https://rail-api.rail.co.il/rjpa/api/v1/timetable/searchTrainForMobile")).toBe(false)
  process.env.EGRESS_PROXY_RELAY_RAIL = "true"
  expect(isRelayedHost("https://rail-api.rail.co.il/rjpa/api/v1/timetable/searchTrainForMobile")).toBe(true)
})

test("the deadline timer is cleared once the response is read (a pending timer keeps a Durable Object awake and billed)", async () => {
  const pending = new Set<unknown>()
  const realSetTimeout = globalThis.setTimeout
  const realClearTimeout = globalThis.clearTimeout
  const realAbortTimeout = AbortSignal.timeout
  const abortTimeout = mock(realAbortTimeout)
  globalThis.setTimeout = ((handler: () => void, ms?: number) => {
    const id = realSetTimeout(() => {
      pending.delete(id)
      handler()
    }, ms)
    pending.add(id)
    return id
  }) as typeof setTimeout
  globalThis.clearTimeout = ((id: Parameters<typeof clearTimeout>[0]) => {
    pending.delete(id)
    realClearTimeout(id)
  }) as typeof clearTimeout
  AbortSignal.timeout = abortTimeout

  try {
    const response = await railApiFetch("/common/api/v1/railupdates/?LanguageId=Hebrew")
    expect(await response.json()).toEqual({ ok: true })
    expect(pending.size).toBe(0)
    // AbortSignal.timeout() arms a timer nothing can clear.
    expect(abortTimeout).not.toHaveBeenCalled()
  } finally {
    globalThis.setTimeout = realSetTimeout
    globalThis.clearTimeout = realClearTimeout
    AbortSignal.timeout = realAbortTimeout
  }
})

test("a hung rail API request is aborted at the deadline with a TimeoutError", async () => {
  globalThis.fetch = mock(
    (_url: string | URL | Request, init?: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => reject(init.signal!.reason))
      }),
  ) as typeof fetch

  const error = await railApiFetch("/common/api/v1/railupdates/", { retries: 2, timeoutMs: 20 }).catch((e) => e)
  expect(error?.name).toBe("TimeoutError")
  // The deadline covers the retries too: an aborted call is not attempted again.
  expect(globalThis.fetch).toHaveBeenCalledTimes(1)
})

test("the response keeps its status and body after being read under the deadline", async () => {
  globalThis.fetch = mock(async () => Response.json({ error: "nope" }, { status: 404 })) as typeof fetch
  const response = await railApiFetch("/common/api/v1/missing")
  expect(response.status).toBe(404)
  expect(await response.json()).toEqual({ error: "nope" })
})

test("a hung attempt is given up at its own deadline and tried again inside the call's", async () => {
  let attempts = 0
  globalThis.fetch = mock((_url: string | URL | Request, init?: RequestInit) => {
    attempts++
    if (attempts > 1) return Promise.resolve(Response.json({ ok: true }))
    return new Promise<Response>((_resolve, reject) => {
      init?.signal?.addEventListener("abort", () => reject(init.signal!.reason))
    })
  }) as typeof fetch

  const response = await railApiFetch("/common/api/v1/railupdates/", { retries: 2, timeoutMs: 2_000, attemptTimeoutMs: 20 })
  expect(await response.json()).toEqual({ ok: true })
  expect(globalThis.fetch).toHaveBeenCalledTimes(2)
})

test("hung attempts end with a TimeoutError once the retries run out", async () => {
  globalThis.fetch = mock(
    (_url: string | URL | Request, init?: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => reject(init.signal!.reason))
      }),
  ) as typeof fetch

  const error = await railApiFetch("/common/api/v1/railupdates/", { retries: 1, timeoutMs: 2_000, attemptTimeoutMs: 20 }).catch(
    (e) => e,
  )
  expect(error?.name).toBe("TimeoutError")
  expect(globalThis.fetch).toHaveBeenCalledTimes(2)
})

test("the caller's signal gives the call up", async () => {
  globalThis.fetch = mock(
    (_url: string | URL | Request, init?: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => reject(init.signal!.reason))
      }),
  ) as typeof fetch

  const controller = new AbortController()
  const call = railApiFetch("/common/api/v1/railupdates/", { retries: 2, signal: controller.signal }).catch((e) => e)
  controller.abort(new Error("not needed"))
  expect((await call)?.message).toBe("not needed")
  expect(globalThis.fetch).toHaveBeenCalledTimes(1)
})

const departingAt = (...times: string[]) => ({
  result: {
    travels: times.map((time) => ({
      departureTime: `2026-12-23T${time}:00`,
      arrivalTime: `2026-12-23T${time}:00`,
      freeSeats: 0,
      travelMessages: [],
      trains: [],
    })),
  },
})

test("searches go upstream at noon, except in the small hours, which also list the previous service day", () => {
  expect(cacheFriendlyHour("08:11")).toBe("12:00")
  expect(cacheFriendlyHour("21:05")).toBe("12:00")
  expect(cacheFriendlyHour("04:00")).toBe("12:00")
  expect(cacheFriendlyHour("03:59")).toBe("03:59")
  expect(cacheFriendlyHour("00:00")).toBe("00:00")
  expect(cacheFriendlyHour("not an hour")).toBe("not an hour")
})

// The rail API's own answers (4900 -> 2800 on 2026-12-23): 12:00 by departure -> 27, the travel before the first at or after it.
test("startFromIndex is the travel before the first one at or after the asked hour, as the rail API gives it", () => {
  const result = departingAt("11:47", "11:52", "12:17", "23:58")
  const index = (hour: string) =>
    withStartFromIndex(result, { date: "2026-12-23", hour, scheduleType: "ByDeparture" }).result.startFromIndex
  expect(index("12:00")).toBe(1)
  expect(index("11:47")).toBe(0)
  expect(index("00:30")).toBe(0)
  expect(index("23:59")).toBe(3)
})

test("a search after the day's last train is sent again as asked, which adds the next day's trains", async () => {
  const hours: string[] = []
  globalThis.fetch = mock(async (_url: string | URL | Request, init?: RequestInit) => {
    const { hour } = JSON.parse(String(init?.body))
    hours.push(hour)
    return Response.json(hour === "12:00" ? departingAt("08:00", "23:00") : departingAt("08:00", "23:00", "23:30"))
  }) as typeof fetch

  const search = {
    fromStation: 4900,
    toStation: 2800,
    date: "2026-12-23",
    scheduleType: "ByDeparture" as const,
    languageId: "Hebrew",
  }
  await searchTimetableOnRailApi({ ...search, hour: "18:00" })
  expect(hours).toEqual(["12:00"])

  hours.length = 0
  const late = await searchTimetableOnRailApi({ ...search, hour: "23:10" })
  expect(hours).toEqual(["12:00", "23:10"])
  expect(late.result.travels).toHaveLength(3)
  expect(late.result.startFromIndex).toBe(1)
})

test("when the search sent again as asked fails, the first answer is kept", async () => {
  globalThis.fetch = mock(async (_url: string | URL | Request, init?: RequestInit) => {
    const { hour } = JSON.parse(String(init?.body))
    return hour === "12:00" ? Response.json(departingAt("08:00", "23:00")) : new Response("bad", { status: 400 })
  }) as typeof fetch
  const search = { fromStation: 4900, toStation: 2800, date: "2026-12-23", scheduleType: "ByDeparture" as const }
  const late = await searchTimetableOnRailApi({ ...search, hour: "23:10", languageId: "Hebrew" })
  expect(late.result.travels).toHaveLength(2)
  expect(late.result.startFromIndex).toBe(1)
})

test("a later request of the same call gets only what is left of its deadline", () => {
  const startedAt = Date.now() - 20_000
  const left = timingLeft({ timeoutMs: 25_000, attemptTimeoutMs: 15_000 }, startedAt)!
  expect(left.timeoutMs).toBeGreaterThan(4_000)
  expect(left.timeoutMs).toBeLessThanOrEqual(5_000)
  expect(left.attemptTimeoutMs).toBe(left.timeoutMs)
  expect(timingLeft({ timeoutMs: 25_000 }, Date.now() - 30_000)).toBeUndefined()
})
