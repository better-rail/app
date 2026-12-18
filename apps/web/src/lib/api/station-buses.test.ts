import { expect, test } from "bun:test"
import { busesUrl, fetchStationBuses } from "./station-buses"
import fixture from "../buses.fixture.json"

const search = { stationId: "3100", time: 1797596580000, locale: "he" as const }

test("the buses live beside the rail API's mount", () => {
  expect(busesUrl("https://api.better-rail.co.il/api/v1/rail-api", search)).toBe(
    "https://api.better-rail.co.il/api/v1/stations/3100/buses?time=1797596580000&locale=he",
  )
  expect(busesUrl("http://127.0.0.1:8787/api/v1/rail-api/", { ...search, locale: "en" })).toBe(
    "http://127.0.0.1:8787/api/v1/stations/3100/buses?time=1797596580000&locale=en",
  )
})

test("answers with the server's buses", async () => {
  const asked: string[] = []
  const fetcher = (async (url: string) => {
    asked.push(url)
    return Response.json(fixture)
  }) as unknown as typeof fetch
  const buses = await fetchStationBuses(search, "better-rail.co.il", fetcher)
  expect(asked).toEqual(["https://api.better-rail.co.il/api/v1/stations/3100/buses?time=1797596580000&locale=he"])
  expect(buses?.stops).toHaveLength(2)
  expect(buses?.departures).toHaveLength(10)
})

test("is null when the server can't say", async () => {
  const answering = (response: () => Response | Promise<Response>) => (async () => response()) as unknown as typeof fetch
  // An API deployed before the endpoint existed
  expect(
    await fetchStationBuses(
      search,
      null,
      answering(() => new Response("Not Found", { status: 404 })),
    ),
  ).toBeNull()
  expect(
    await fetchStationBuses(
      search,
      null,
      answering(() => Response.json({ error: "x" }, { status: 502 })),
    ),
  ).toBeNull()
  expect(
    await fetchStationBuses(
      search,
      null,
      answering(() => new Response("<html>")),
    ),
  ).toBeNull()
  expect(
    await fetchStationBuses(
      search,
      null,
      answering(() => Response.json({ stops: "?" })),
    ),
  ).toBeNull()
  expect(
    await fetchStationBuses(
      search,
      null,
      answering(() => Promise.reject(new Error("offline"))),
    ),
  ).toBeNull()
})
