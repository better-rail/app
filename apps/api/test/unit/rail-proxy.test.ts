import { afterEach, beforeEach, expect, mock, test } from "bun:test"
import { proxySearchTrainRequest, proxyTimetableSearch } from "../../src/routes/proxy"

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
    fromStation: 3700,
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

// A pair the server adds changes to (requests/rail-shortcuts.ts): out of Jerusalem-Yitzhak Navon by Pa'ate Modi'in.
const JERUSALEM = 680
const PAATE_MODIIN = 300
const HOF_HACARMEL = 2300

const leg = (trainNumber: number, from: number, to: number, departure: string, arrival: string) => ({
  trainNumber,
  orignStation: from,
  destinationStation: to,
  departureTime: departure,
  arrivalTime: arrival,
  stopStations: [],
})
const journey = (...trains: ReturnType<typeof leg>[]) => ({
  departureTime: trains[0].departureTime,
  arrivalTime: trains[trains.length - 1].arrivalTime,
  freeSeats: 0,
  travelMessages: [],
  trains,
})

/**
 * The rail API's last listed train leaves at 22:30, and the 22:45 to Pa'ate Modi'in still meets a train on, a change
 * only the server adds. Asked after 22:30, the rail API lists the next day's trains too.
 */
const railApiWithALateChange = () => {
  const asked: string[] = []
  const today = [
    journey(leg(712, JERUSALEM, HOF_HACARMEL, "2026-12-23T09:26:00", "2026-12-23T11:30:00")),
    journey(leg(790, JERUSALEM, HOF_HACARMEL, "2026-12-23T22:30:00", "2026-12-24T00:20:00")),
  ]
  const tomorrow = [journey(leg(702, JERUSALEM, HOF_HACARMEL, "2026-12-24T05:26:00", "2026-12-24T07:30:00"))]
  globalThis.fetch = mock(async (_url: string | URL | Request, init?: RequestInit) => {
    const { fromStation, toStation, hour } = JSON.parse(String(init?.body))
    asked.push(`${fromStation}>${toStation} ${hour}`)
    let travels
    if (toStation === PAATE_MODIIN) {
      travels = [journey(leg(596, JERUSALEM, PAATE_MODIIN, "2026-12-23T22:45:00", "2026-12-23T23:00:00"))]
    } else if (fromStation === PAATE_MODIIN) {
      travels = [journey(leg(196, PAATE_MODIIN, HOF_HACARMEL, "2026-12-23T23:07:00", "2026-12-24T00:31:00"))]
    } else {
      travels = hour === "12:00" ? today : [...today, ...tomorrow]
    }
    return Response.json({ result: { travels } })
  }) as typeof fetch
  return asked
}

const shortcutRequest = (hour: string) => ({
  ...request(hour),
  body: { ...request(hour).body, fromStation: JERUSALEM, toStation: HOF_HACARMEL },
})

const listed = (reply: { body: unknown }) =>
  (reply.body as any).result.travels.map((travel: any) => [travel.departureTime.slice(5, 16), travel.isAdded])

test("a change the server adds is marked, so the rail API's own last train can still be told", async () => {
  const asked = railApiWithALateChange()
  const reply = await proxyTimetableSearch(shortcutRequest("10:00"))
  expect(asked.filter((sent) => sent.startsWith(`${JERUSALEM}>${HOF_HACARMEL}`))).toEqual([`${JERUSALEM}>${HOF_HACARMEL} 12:00`])
  expect(listed(reply)).toEqual([
    ["12-23T09:26", undefined],
    ["12-23T22:30", undefined],
    ["12-23T22:45", true],
  ])
})

test("asked after the rail API's last train but before an added change, the next day's trains are still listed", async () => {
  const asked = railApiWithALateChange()
  const reply = await proxyTimetableSearch(shortcutRequest("22:40"))
  // Decided on the rail API's own travels: the added 22:45 doesn't make 22:40 a daytime search.
  expect(asked.filter((sent) => sent.startsWith(`${JERUSALEM}>${HOF_HACARMEL}`))).toEqual([
    `${JERUSALEM}>${HOF_HACARMEL} 12:00`,
    `${JERUSALEM}>${HOF_HACARMEL} 22:40`,
  ])
  expect(listed(reply)).toEqual([
    ["12-23T09:26", undefined],
    ["12-23T22:30", undefined],
    ["12-23T22:45", true],
    ["12-24T05:26", undefined],
  ])
  // Without the mark, the answer would read as having a train on the asked day after the asked time.
  const own = (reply.body as any).result.travels.filter((travel: any) => !travel.isAdded)
  expect(own.some((travel: any) => travel.departureTime.startsWith("2026-12-23") && travel.departureTime >= "2026-12-23T22:40:00")).toBe(false)
})

test("the legacy GET search marks an added change the same way", async () => {
  railApiWithALateChange()
  const reply = await proxySearchTrainRequest({
    ...shortcutRequest("10:00"),
    method: "GET",
    body: undefined,
    query: {
      fromStation: String(JERUSALEM),
      toStation: String(HOF_HACARMEL),
      date: "2026-12-23",
      hour: "10:00",
      scheduleType: "1",
      systemType: "2",
      languageId: "Hebrew",
    },
  })
  expect(listed(reply)).toEqual([
    ["12-23T09:26", undefined],
    ["12-23T22:30", undefined],
    ["12-23T22:45", true],
  ])
})

test("an answer the server adds nothing to carries no mark", async () => {
  const reply = await proxyTimetableSearch(request("09:30"))
  expect((reply.body as any).result.travels.some((travel: any) => "isAdded" in travel)).toBe(false)
})
