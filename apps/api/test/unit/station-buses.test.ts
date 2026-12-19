import { afterEach, beforeEach, describe, expect, mock, test } from "bun:test"

import {
  BUSES_HORIZON_MS,
  BUSES_MAX_AGE_MS,
  StationBusesUnavailable,
  busDestination,
  busesWindowStart,
  distanceMeters,
  getStationBuses,
  localizeStationBuses,
  mergeStationBuses,
  normalizeStationBuses,
  operatorColor,
  operatorName,
} from "../../src/requests/station-buses"
// The rail API's answer for Hadera West at 14:23 on 2026-12-18, with one visit made live and one given the year-1
// scheduled time other stations' answers carry.
import answer from "./fixtures/mot-updates-3100.json"

const START = Date.parse("2026-12-18T14:23:00+02:00")
const at = (clock: string) => Date.parse(`2026-12-18T${clock}:00+02:00`)

describe("normalizeStationBuses", () => {
  const source = normalizeStationBuses(answer.result, 3100, START)
  const buses = localizeStationBuses(source, "he")

  test("lists the station's stop with its distance from the station", () => {
    expect(buses.stops).toEqual([
      { code: "42220", name: "ת.רכבת חדרה מערב/רציפים", lat: 32.438802, lon: 34.900417, distance: expect.any(Number) },
    ])
    // The rail website says 118 m
    expect(buses.stops[0].distance).toBeGreaterThan(60)
    expect(buses.stops[0].distance).toBeLessThan(200)
  })

  test("lists each departure once, by time", () => {
    expect(buses.departures.map((d) => `${d.line} ${new Date(d.time).toISOString().slice(11, 16)}`)).toEqual([
      "60א 12:30",
      "52 12:36",
      "20 12:42",
      "63 12:45",
      "8א 12:46",
      "8 12:51",
      // Listed twice by the rail API
      "15 12:52",
      "22 12:53",
    ])
  })

  test("names the line, its operator and where it ends", () => {
    expect(buses.departures[0]).toEqual({
      lineId: "18:60א:1",
      routeId: "12240",
      line: "60א",
      operator: "קווים",
      color: operatorColor(18),
      destination: "קידמה/התמדה",
      destinationLat: 32.462767,
      destinationLon: 35.058217,
      stopCode: "42220",
      time: at("14:30"),
      scheduledTime: at("14:30"),
      live: false,
    })
  })

  test("writes a gershayim for the rail API's doubled apostrophe", () => {
    expect(buses.departures[1].destination).toBe('קופ"ח כללית')
  })

  test("marks a bus on the road as live and keeps its timetable time", () => {
    expect(buses.departures[2]).toMatchObject({ line: "20", live: true, time: at("14:42"), scheduledTime: at("14:40") })
  })

  test("has no scheduled time for the rail API's year-1 placeholder", () => {
    expect(buses.departures[3]).toMatchObject({ line: "63", scheduledTime: null, time: at("14:45") })
  })

  test("falls back from an empty Russian name to the English one", () => {
    const ru = localizeStationBuses(source, "ru")
    expect(ru.stops[0].name).toBe("Hadera West Rail Station/Platforms")
    expect(ru.departures[0]).toMatchObject({ destination: "Kidma/Hatmada", operator: "Kavim" })
    expect(localizeStationBuses(source, "ar").departures[1].destination).toBe("صندوق مرضى كلليت")
  })

  test("is empty for an answer without deliveries", () => {
    for (const result of [
      undefined,
      null,
      {},
      { motResponse: { siri: { serviceDelivery: { stopMonitoringDelivery: [{}] } } } },
    ]) {
      expect(normalizeStationBuses(result, 3100, START)).toEqual({ stationId: 3100, time: START, stops: [], departures: [] })
    }
  })

  test("keeps a stop the rail API doesn't describe, without a distance", () => {
    const visit = answer.result.motResponse.siri.serviceDelivery.stopMonitoringDelivery[0].monitoredStopVisit[0]
    const result = { motResponse: { siri: { serviceDelivery: { stopMonitoringDelivery: [{ monitoredStopVisit: [visit] }] } } } }
    const { stops, departures } = localizeStationBuses(normalizeStationBuses(result, 3100, START), "en")
    expect(stops).toEqual([{ code: "42220", name: "", lat: 0, lon: 0, distance: null }])
    expect(departures[0]).toMatchObject({ destination: "", destinationLat: null, destinationLon: null })
  })
})

test("operatorColor is the brand's colour, or null for an operator without one", () => {
  expect(operatorColor(3)).toMatch(/^#[0-9A-F]{6}$/)
  expect(operatorColor(9999)).toBeNull()
  expect(operatorColor(null)).toBeNull()
})

test("operatorName is Hebrew for Hebrew and Latin otherwise", () => {
  expect(operatorName(3, "he")).toBe("אגד")
  expect(operatorName(3, "ar")).toBe("Egged")
  expect(operatorName(9999, "he")).toBeNull()
  expect(operatorName(null, "en")).toBeNull()
})

test("distanceMeters measures a straight line", () => {
  // One minute of latitude is a nautical mile
  expect(distanceMeters({ lat: 32, lon: 35 }, { lat: 32 + 1 / 60, lon: 35 })).toBeCloseTo(1853, -1)
})

test("mergeStationBuses lists the next window's departures after this one's, and a boundary one once", () => {
  const first = normalizeStationBuses(answer.result, 3100, START)
  const shift = 30 * 60_000
  const next = { ...first, time: START + shift, departures: first.departures.map((d) => ({ ...d, time: d.time + shift })) }
  const boundary = { ...first.departures[0], time: next.departures[0].time }
  const merged = mergeStationBuses([{ ...first, departures: [...first.departures, boundary] }, next])
  expect(merged.time).toBe(START)
  expect(merged.departures).toHaveLength(first.departures.length * 2)
  expect(merged.departures.map((d) => d.time)).toEqual([...merged.departures.map((d) => d.time)].sort((a, b) => a - b))
  expect(merged.stops.map((s) => s.code)).toEqual(first.stops.map((s) => s.code))
})

test("mergeStationBuses keeps one window's departures that only their destination ids told apart", () => {
  const first = normalizeStationBuses(answer.result, 3100, START)
  // Two journeys of a line from one stop in the same minute, to destinations the MOT names alike
  const twin = { ...first.departures[0] }
  const merged = mergeStationBuses([{ ...first, departures: [...first.departures, twin] }])
  expect(merged.departures).toHaveLength(first.departures.length + 1)
})

test("busDestination drops a terminal's drop-off suffix, in every language", () => {
  expect(busDestination("Tel Aviv Savidor Train Station/Alight")).toBe("Tel Aviv Savidor Train Station")
  expect(busDestination("TA University /Disembark")).toBe("TA University")
  for (const name of ["Cemetery Terminal/Drop-Off", "Cemetery Terminal/Drop-off", "Cemetery Terminal/Dropoff", "Cemetery Terminal/Drop Off"]) {
    expect(busDestination(name)).toBe("Cemetery Terminal")
  }
  expect(busDestination('מסוף אוניברסיטת ת"א/הורדה')).toBe('מסוף אוניברסיטת ת"א')
  expect(busDestination("محطة طرفية ريدينغ/نزول")).toBe("محطة طرفية ريدينغ")
  expect(busDestination("مجمع اور يهودا /تنزيل")).toBe("مجمع اور يهودا")
  expect(busDestination("م.كرمليت/إنزال")).toBe("م.كرمليت")
  // A street after the slash, a Metronit stop, and a name that's only the suffix stay
  expect(busDestination("Leonardo De Vinci/Kaplan")).toBe("Leonardo De Vinci/Kaplan")
  expect(busDestination("Haifa Center/Metronit Alight")).toBe("Haifa Center/Metronit Alight")
  expect(busDestination("/הורדה")).toBe("/הורדה")
})

describe("busesWindowStart", () => {
  const now = at("14:00") + 42_000

  test("is the asked time, to the minute", () => {
    expect(busesWindowStart(at("14:23") + 30_000, now)).toBe(at("14:23"))
  })

  test("is now for a missing or past time", () => {
    expect(busesWindowStart(undefined, now)).toBe(at("14:00"))
    expect(busesWindowStart(at("09:00"), now)).toBe(at("14:00"))
  })

  test("is null beyond the horizon", () => {
    expect(busesWindowStart(now + BUSES_HORIZON_MS + 60_000, now)).toBeNull()
    expect(busesWindowStart(now + BUSES_HORIZON_MS, now)).not.toBeNull()
  })
})

describe("getStationBuses", () => {
  const realFetch = globalThis.fetch
  let asked: string[] = []
  let reply: () => Response

  beforeEach(() => {
    asked = []
    reply = () => Response.json(answer)
    process.env.RAIL_URL = "https://rail-api.rail.co.il"
    process.env.RAIL_API_KEY = "key"
    globalThis.fetch = mock(async (url: string | URL | Request) => {
      asked.push(String(url))
      return reply()
    }) as typeof fetch
  })

  afterEach(() => {
    globalThis.fetch = realFetch
  })

  /** The Cache API's two calls, over a map. */
  const fakeCache = () => {
    const entries = new Map<string, Response>()
    return {
      match: async (key: string) => entries.get(key)?.clone(),
      put: async (key: string, response: Response) => void entries.set(key, response),
    } as unknown as Cache
  }

  test("asks the rail API for the hour's two windows in Israel's time", async () => {
    const buses = await getStationBuses(3100, at("14:23"), "he", { now: at("13:40") })
    expect(asked).toEqual([
      "https://rail-api.rail.co.il/common/api/v1/MotUpdates/GetMotUpdatesByTrainStation?stationId=3100&startTime=2026-12-18%2014%3A23",
      "https://rail-api.rail.co.il/common/api/v1/MotUpdates/GetMotUpdatesByTrainStation?stationId=3100&startTime=2026-12-18%2014%3A53",
    ])
    expect(buses.time).toBe(at("14:23"))
    // Both windows answer the same departures here, which the merge lists once
    expect(buses.departures).toHaveLength(8)
  })

  test("asks from now for a train that already arrived", async () => {
    await getStationBuses(3100, at("12:00"), "he", { now: at("13:40") + 5_000 })
    expect(asked[0]).toEndWith("startTime=2026-12-18%2013%3A40")
  })

  test("answers a second rider from the cache, in their language", async () => {
    const cache = fakeCache()
    await getStationBuses(3100, at("14:23"), "he", { cache, now: at("13:40") })
    const again = await getStationBuses(3100, at("14:23"), "en", { cache, now: at("13:40") + BUSES_MAX_AGE_MS })
    expect(asked).toHaveLength(2)
    expect(again.departures[0].operator).toBe("Kavim")

    await getStationBuses(3100, at("14:23"), "he", { cache, now: at("13:40") + BUSES_MAX_AGE_MS + 1 })
    expect(asked).toHaveLength(4)
  })

  test("has no buses for a station the rail API refuses, or a time beyond the horizon", async () => {
    reply = () => Response.json({ statusCode: 400, errorMessages: ["Invalid parameters"], result: null }, { status: 400 })
    expect(await getStationBuses(3100, undefined, "he", { now: at("13:40") })).toEqual({
      stationId: 3100,
      time: at("13:40"),
      stops: [],
      departures: [],
    })

    const far = at("13:40") + 3 * BUSES_HORIZON_MS
    expect((await getStationBuses(3100, far, "he", { now: at("13:40") })).departures).toEqual([])
    expect(asked).toHaveLength(2)
  })

  test("fails when the rail API does", async () => {
    reply = () => new Response("<html>blocked</html>", { status: 403 })
    const failure = await getStationBuses(3100, undefined, "he").catch((error) => error)
    expect(failure).toBeInstanceOf(StationBusesUnavailable)
    expect(failure.status).toBe(502)

    reply = () => new Response("<html>challenge</html>", { status: 200 })
    expect(((await getStationBuses(3100, undefined, "he").catch((error) => error)) as StationBusesUnavailable).status).toBe(502)

    delete process.env.RAIL_API_KEY
    expect(((await getStationBuses(3100, undefined, "he").catch((error) => error)) as StationBusesUnavailable).status).toBe(503)
  })
})
