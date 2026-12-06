import { afterEach, beforeEach, expect, mock, test } from "bun:test"
import { proxyTimetableSearch } from "../../src/routes/proxy"

const realFetch = globalThis.fetch
let sentHours: string[] = []

beforeEach(() => {
  sentHours = []
  process.env.RAIL_URL = "https://rail-api.rail.co.il"
  process.env.RAIL_API_KEY = "key"
  globalThis.fetch = mock(async (_url: string | URL | Request, init?: RequestInit) => {
    sentHours.push(JSON.parse(String(init?.body)).hour)
    return Response.json({
      result: {
        startFromIndex: 99,
        travels: ["07:00", "09:00", "11:00"].map((time) => ({
          departureTime: `2026-12-23T${time}:00`,
          arrivalTime: `2026-12-23T${time}:00`,
          freeSeats: 0,
          travelMessages: [],
          trains: [],
        })),
      },
    })
  }) as typeof fetch
})

afterEach(() => {
  globalThis.fetch = realFetch
})

const request = (hour: string) => ({
  method: "POST",
  path: "/rjpa/api/v1/timetable/searchTrainForMobile",
  search: "",
  contentType: "application/json",
  body: {
    methodName: "searchTrainLuzForDateTime",
    fromStation: 4900,
    toStation: 2800,
    date: "2026-12-23",
    hour,
    scheduleType: "ByDeparture",
  },
  ip: null,
  query: {},
})

test("a proxied timetable search goes upstream at noon and comes back with the asked hour's startFromIndex", async () => {
  const reply = await proxyTimetableSearch(request("09:30"))
  expect(sentHours).toEqual(["12:00"])
  expect(reply.status).toBe(200)
  expect((reply.body as any).result.startFromIndex).toBe(1)
})

test("a proxied search in the small hours goes upstream as asked", async () => {
  await proxyTimetableSearch(request("01:30"))
  expect(sentHours).toEqual(["01:30"])
})

test("a proxied search after the last train keeps the first answer when the one sent as asked fails", async () => {
  const first = globalThis.fetch
  globalThis.fetch = mock(async (url: string | URL | Request, init?: RequestInit) =>
    JSON.parse(String(init?.body)).hour === "12:00" ? first(url, init) : new Response("down", { status: 503 }),
  ) as typeof fetch
  const reply = await proxyTimetableSearch(request("23:10"))
  expect(sentHours).toEqual(["12:00"])
  expect(reply.status).toBe(200)
  expect((reply.body as any).result.travels).toHaveLength(3)
})
