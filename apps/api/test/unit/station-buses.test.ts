import { afterEach, beforeEach, describe, expect, mock, test } from "bun:test"

import type { BusStop, NearbyBusStop } from "../../src/requests/bus-stops"
import {
  BUSES_HORIZON_MS,
  BUSES_MAX_AGE_MS,
  StationBusesUnavailable,
  busDestination,
  busesWindowStart,
  getStationBuses,
  localizeStationBuses,
  normalizeStationBuses,
  operatorColor,
  operatorName,
} from "../../src/requests/station-buses"
import { parseStopMonitoringResponse } from "../../src/siri/client"

const START = Date.parse("2026-12-18T14:23:00+02:00")
const at = (clock: string) => Date.parse(`2026-12-18T${clock}:00+02:00`)
const iso = (clock: string) => `2026-12-18T${clock}:00+02:00`

const PLATFORMS: NearbyBusStop = {
  code: "42220",
  he: "ת.רכבת חדרה מערב/רציפים",
  en: "Hadera West Rail Station/Platforms",
  ar: "محطة قطار الخضيرة غرب/أرصفة",
  lat: 32.438802,
  lon: 34.900417,
  distance: 123,
  lightRail: false,
}
const STREET: NearbyBusStop = { code: "43462", he: "דרך יצחק שמיר/גיורא צחור", en: null, ar: null, lat: 32.4401, lon: 34.9031, distance: 374, lightRail: true }
const NEARBY = [PLATFORMS, STREET]
const TERMINAL: BusStop = { code: "31000", he: "קידמה/התמדה", en: "Kidma/Hatmada", ar: null, lat: 32.462767, lon: 35.058217 }
const NAMED = new Map([TERMINAL, PLATFORMS].map((stop) => [stop.code, stop]))

type Bus = { stop?: string; line?: string; expected?: string; aimed?: string; live?: boolean; journey?: object; call?: object }

/** A visit the way the live API writes one. */
const bus = ({ stop = "42220", line = "20", expected = "14:42", aimed, live = false, journey = {}, call = {} }: Bus = {}) => ({
  MonitoringRef: stop,
  MonitoredVehicleJourney: {
    LineRef: "12240",
    DirectionRef: "1",
    PublishedLineName: line,
    OperatorRef: "18",
    OriginRef: "40000",
    DestinationRef: "31000",
    ...(live ? { VehicleLocation: { Longitude: "34.9", Latitude: "32.4" } } : {}),
    ...journey,
    MonitoredCall: {
      StopPointRef: stop,
      Order: "7",
      ExpectedArrivalTime: iso(expected),
      ...(aimed ? { AimedArrivalTime: aimed } : {}),
      ...call,
    },
  },
})
const answer = (visits: object[], errors: object[] = []) => ({
  Siri: {
    ServiceDelivery: {
      StopMonitoringDelivery: [{ MonitoredStopVisit: visits }, ...errors.map((ErrorCondition) => ({ ErrorCondition }))],
    },
  },
})
const normalize = (...visits: object[]) =>
  normalizeStationBuses(parseStopMonitoringResponse(answer(visits)).visits, NEARBY, NAMED, 3100, START)

describe("normalizeStationBuses", () => {
  test("names the line, its operator and where it ends", () => {
    const { departures } = localizeStationBuses(normalize(bus({ line: "60א", expected: "14:30", aimed: iso("14:30") })), "he")
    expect(departures).toEqual([
      {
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
      },
    ])
  })

  test("lists the stops that have a departure, nearest first", () => {
    expect(localizeStationBuses(normalize(bus({ stop: "43462" }), bus()), "he").stops).toEqual([
      { code: "42220", name: PLATFORMS.he, hebrewName: PLATFORMS.he, lat: 32.438802, lon: 34.900417, distance: 123, lightRail: false },
      { code: "43462", name: STREET.he, hebrewName: STREET.he, lat: 32.4401, lon: 34.9031, distance: 374, lightRail: true },
    ])
    expect(normalize(bus()).stops.map((stop) => stop.code)).toEqual(["42220"])
  })

  test("lists each departure once, by time and then line", () => {
    const { departures } = normalize(
      bus({ line: "142", expected: "14:50" }),
      bus({ line: "8א", expected: "14:50" }),
      bus({ line: "15", expected: "14:40" }),
      bus({ line: "15", expected: "14:40" }),
      bus({ line: "8", expected: "14:50" }),
    )
    expect(departures.map((d) => d.line)).toEqual(["15", "8", "8א", "142"])
  })

  test("lists a trip once, though SIRI sends it for every vehicle assigned to it", () => {
    const trip = (start: string, VehicleRef: string, journeyRef = "585") => ({
      OriginAimedDepartureTime: iso(start),
      VehicleRef,
      FramedVehicleJourneyRef: { DataFrameRef: "2026-12-18", DatedVehicleJourneyRef: journeyRef },
    })
    const times = (...visits: object[]) => normalize(...visits).departures.map((d) => [d.time, d.live])
    // Before any of them sets off, the earliest
    const planned = [bus({ expected: "14:44", journey: trip("14:20", "1") }), bus({ expected: "14:42", journey: trip("14:20", "2") })]
    expect(times(...planned)).toEqual([[at("14:42"), false]])
    // Then the one on the road
    expect(times(...planned, bus({ expected: "14:47", live: true, journey: trip("14:20", "3") }))).toEqual([[at("14:47"), true]])
    // Different trips share the journey ref "0"
    expect(
      times(
        bus({ expected: "14:42", live: true, journey: trip("14:23", "1", "0") }),
        bus({ expected: "14:49", live: true, journey: trip("14:28", "2", "0") }),
      ),
    ).toHaveLength(2)
  })

  test("marks a bus on the road as live, which SIRI sends without a timetable time", () => {
    expect(normalize(bus({ live: true })).departures[0]).toMatchObject({ live: true, time: at("14:42"), scheduledTime: null })
    expect(normalize(bus({ aimed: "0001-01-01T00:00:00" })).departures[0].scheduledTime).toBeNull()
  })

  test("leaves out a bus that ends at the stop, which nobody can board", () => {
    expect(normalize(bus({ journey: { DestinationRef: "42220" } })).departures).toEqual([])
    // A circular line sets off from the stop it ends at. SIRI never sends the OriginRef that would say so
    const circular = { OriginRef: null, DestinationRef: "42220" }
    expect(normalize(bus({ journey: circular, call: { Order: "1" } })).departures).toHaveLength(1)
    expect(normalize(bus({ journey: circular, call: { Order: "30" } })).departures).toEqual([])
  })

  test("leaves out a cancelled bus, and one without a line or a time", () => {
    expect(
      normalize(
        bus({ call: { ArrivalStatus: "cancelled" } }),
        bus({ journey: { PublishedLineName: "" } }),
        bus({ call: { ExpectedArrivalTime: null } }),
      ).departures,
    ).toEqual([])
  })

  test("falls back to the names the feed has", () => {
    const source = normalize(bus(), bus({ stop: "43462" }))
    // No Russian in the feed
    expect(localizeStationBuses(source, "ru").stops.map((s) => s.name)).toEqual([PLATFORMS.en!, STREET.he])
    expect(localizeStationBuses(source, "ru").departures[0]).toMatchObject({ destination: "Kidma/Hatmada", operator: "Kavim" })
    expect(localizeStationBuses(source, "ar").stops[0].name).toBe(PLATFORMS.ar!)
    expect(localizeStationBuses(source, "ar").departures[0].destination).toBe("Kidma/Hatmada")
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
  let asked: URL[] = []
  let reply: () => Response | Promise<Response>
  const stops = {
    near: async (): Promise<NearbyBusStop[] | null> => NEARBY,
    byCode: async (codes: string[]) => new Map([...NAMED].filter(([code]) => codes.includes(code))),
  }
  const failure = async (promise: Promise<unknown>) => (await promise.catch((error) => error)) as StationBusesUnavailable

  beforeEach(() => {
    asked = []
    reply = () => Response.json(answer([bus()]))
    process.env.SIRI_URL = "https://siri.example/2.8"
    process.env.SIRI_KEY = "secret-key"
    globalThis.fetch = mock(async (url: string | URL | Request) => {
      asked.push(new URL(String(url)))
      return reply()
    }) as unknown as typeof fetch
  })

  afterEach(() => {
    globalThis.fetch = realFetch
    delete process.env.SIRI_URL
    delete process.env.SIRI_KEY
  })

  /** The Cache API's two calls, over a map. */
  const fakeCache = () => {
    const entries = new Map<string, Response>()
    return {
      match: async (key: string) => entries.get(key)?.clone(),
      put: async (key: string, response: Response) => void entries.set(key, response),
    } as unknown as Cache
  }

  test("asks SIRI once, for the hour from the arrival at all of the station's stops", async () => {
    const buses = await getStationBuses(3100, at("14:23"), "he", { now: at("13:40"), stops })
    expect(asked).toHaveLength(1)
    expect(asked[0].origin + asked[0].pathname).toBe("https://siri.example/2.8/json")
    expect(asked[0].searchParams.get("MonitoringRef")).toBe("42220,43462")
    expect(asked[0].searchParams.get("StartTime")).toBe("20261218T142300P02")
    expect(asked[0].searchParams.get("PreviewInterval")).toBe("PT1H")
    expect(buses.time).toBe(at("14:23"))
    expect(buses.departures[0].destination).toBe("קידמה/התמדה")
  })

  test("answers a second rider from the cache, in their language", async () => {
    const cache = fakeCache()
    await getStationBuses(3100, at("14:23"), "he", { cache, now: at("13:40"), stops })
    const again = await getStationBuses(3100, at("14:23"), "en", { cache, now: at("13:40") + BUSES_MAX_AGE_MS, stops })
    expect(asked).toHaveLength(1)
    expect(again.departures[0].operator).toBe("Kavim")

    await getStationBuses(3100, at("14:23"), "he", { cache, now: at("13:40") + BUSES_MAX_AGE_MS + 1, stops })
    expect(asked).toHaveLength(2)
  })

  test("doesn't ask for a station without stops, or a time beyond the horizon", async () => {
    const none = { ...stops, near: async () => [] }
    expect(await getStationBuses(3100, undefined, "he", { now: at("13:40"), stops: none })).toEqual({
      stationId: 3100,
      time: at("13:40"),
      stops: [],
      departures: [],
    })
    const far = at("13:40") + 3 * BUSES_HORIZON_MS
    expect((await getStationBuses(3100, far, "he", { now: at("13:40"), stops })).departures).toEqual([])
    expect(asked).toHaveLength(0)
  })

  test("still lists the other stops' buses when SIRI doesn't know one", async () => {
    const unknown = { OtherError: { ErrorText: "740" }, Description: "Stop 43462 does not exist in the system" }
    reply = () => Response.json(answer([bus()], [unknown]))
    expect((await getStationBuses(3100, undefined, "he", { now: at("13:40"), stops })).departures).toHaveLength(1)
    reply = () => Response.json(answer([], [unknown]))
    expect((await getStationBuses(3100, undefined, "he", { now: at("13:40"), stops })).departures).toEqual([])
  })

  test("fails when SIRI does, a refusal inside a 200 included, without giving the key away", async () => {
    const ask = () => failure(getStationBuses(3100, undefined, "he", { now: at("13:40"), stops }))
    reply = () => Response.json(answer([], [{ OtherError: { ErrorText: "API key is not authorized" } }]))
    expect(await ask()).toBeInstanceOf(StationBusesUnavailable)
    expect((await ask()).status).toBe(502)

    // An answer without deliveries isn't a station without buses, and neither is an unknown key
    reply = () => Response.json({})
    expect((await ask()).status).toBe(502)
    reply = () => Response.json(answer([], [{ Description: "Key secret-key does not exist" }]))
    const unknownKey = await ask()
    expect(unknownKey.status).toBe(502)
    expect(unknownKey.message).not.toContain("secret-key")

    reply = () => Promise.reject(new Error(`connect failed: ${asked.at(-1)}`))
    const unreachable = await ask()
    expect(unreachable.status).toBe(502)
    expect(unreachable.message).not.toContain("secret-key")
  })

  test("is unavailable without a key, a feed with bus stops, or the database", async () => {
    const now = at("13:40")
    const noFeed = { ...stops, near: async () => null }
    expect((await failure(getStationBuses(3100, undefined, "he", { now, stops: noFeed }))).status).toBe(503)
    const broken = { ...stops, near: async () => Promise.reject(new Error("no such table: station_bus_stops")) }
    expect((await failure(getStationBuses(3100, undefined, "he", { now, stops: broken }))).status).toBe(503)
    delete process.env.SIRI_KEY
    expect((await failure(getStationBuses(3100, undefined, "he", { now, stops }))).status).toBe(503)
    expect(asked).toHaveLength(0)
  })
})
