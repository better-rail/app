import { afterEach, beforeEach, describe, expect, mock, test } from "bun:test"
import { searchViaOnRailApi, stitchViaTravels } from "../../src/requests/rail-via"
import type { RailApiRouteItem, StopStation, Train } from "../../src/types/rail-response"

const DATE = "2026-09-14"
const NAHARIYA = 1600
const BINYAMINA = 2300
const SAVIDOR = 3700
const JERUSALEM = 680

const train = (
  trainNumber: number,
  from: number,
  to: number,
  departure: string,
  arrival: string,
  [originPlatform, destPlatform] = [1, 1],
): Train => ({
  trainNumber,
  orignStation: from,
  destinationStation: to,
  originPlatform,
  destPlatform,
  freeSeats: 100,
  departureTime: `${DATE}T${departure}:00`,
  arrivalTime: `${DATE}T${arrival}:00`,
  stopStations: [],
  handicap: 0,
  crowded: 0,
  trainPosition: null,
  routeStations: [],
})

const travel = (...trains: Train[]): RailApiRouteItem => ({
  departureTime: trains[0].departureTime,
  arrivalTime: trains[trains.length - 1].arrivalTime,
  freeSeats: 100,
  travelMessages: [],
  trains,
})

const stop = (stationId: number, time: string): StopStation => ({
  stationId,
  arrivalTime: `${DATE}T${time}:00`,
  departureTime: `${DATE}T${time}:00`,
  platform: 1,
  crowded: 0,
})

const trainNumbers = (journey: RailApiRouteItem) => journey.trains.map((t) => t.trainNumber)

describe("stitchViaTravels", () => {
  test("joins each journey to the station with the onward journey that gets in first", () => {
    const toVia = [travel(train(157, NAHARIYA, SAVIDOR, "08:15", "10:01", [2, 3]))]
    const onward = [
      travel(train(501, SAVIDOR, JERUSALEM, "10:04", "10:40")), // a three-minute change is too short
      travel(train(503, SAVIDOR, JERUSALEM, "10:08", "10:52")),
      travel(train(505, SAVIDOR, JERUSALEM, "10:12", "10:47")),
    ]

    const joined = stitchViaTravels(toVia, onward)
    expect(joined).toHaveLength(1)
    expect(trainNumbers(joined[0])).toEqual([157, 505])
    expect(joined[0].departureTime).toBe(`${DATE}T08:15:00`)
    expect(joined[0].arrivalTime).toBe(`${DATE}T10:47:00`)
  })

  test("allows a four-minute change on the same platform", () => {
    const toVia = [travel(train(157, NAHARIYA, SAVIDOR, "08:15", "10:01", [2, 3]))]
    const onward = [travel(train(501, SAVIDOR, JERUSALEM, "10:05", "10:40", [3, 1]))]

    expect(trainNumbers(stitchViaTravels(toVia, onward)[0])).toEqual([157, 501])
  })

  test("allows a four-minute change across a Savidor island", () => {
    const toVia = [travel(train(157, NAHARIYA, SAVIDOR, "08:15", "10:01", [2, 1]))]
    const onward = [travel(train(501, SAVIDOR, JERUSALEM, "10:05", "10:40", [2, 1]))]

    expect(trainNumbers(stitchViaTravels(toVia, onward)[0])).toEqual([157, 501])
  })

  test("keeps a train running straight through the station as one train", () => {
    const toVia = [
      travel({ ...train(157, NAHARIYA, SAVIDOR, "08:15", "10:01", [2, 3]), stopStations: [stop(BINYAMINA, "09:26")] }),
    ]
    const onward = [
      travel(train(157, SAVIDOR, JERUSALEM, "10:03", "10:50", [3, 1])),
      travel(train(505, SAVIDOR, JERUSALEM, "10:12", "10:55")),
    ]

    const [joined] = stitchViaTravels(toVia, onward)
    expect(trainNumbers(joined)).toEqual([157])
    expect(joined.trains[0]).toMatchObject({
      orignStation: NAHARIYA,
      destinationStation: JERUSALEM,
      arrivalTime: `${DATE}T10:50:00`,
    })
    expect(joined.trains[0].stopStations.map((s) => s.stationId)).toEqual([BINYAMINA, SAVIDOR])
  })

  test("drops a journey with no onward train inside the connection window", () => {
    const toVia = [travel(train(157, NAHARIYA, SAVIDOR, "08:15", "10:01"))]
    const onward = [travel(train(501, SAVIDOR, JERUSALEM, "11:30", "12:10"))]

    expect(stitchViaTravels(toVia, onward)).toEqual([])
  })

  test("lists journeys by departure, direct ones first", () => {
    const direct = travel(train(157, NAHARIYA, SAVIDOR, "08:15", "10:01"))
    const withChange = travel(train(101, NAHARIYA, BINYAMINA, "08:15", "08:40"), train(201, BINYAMINA, SAVIDOR, "08:50", "10:05"))
    const earlier = travel(train(155, NAHARIYA, SAVIDOR, "07:15", "09:01"))
    const onward = [
      travel(train(501, SAVIDOR, JERUSALEM, "10:12", "10:47")),
      travel(train(499, SAVIDOR, JERUSALEM, "09:12", "09:47")),
    ]

    const joined = stitchViaTravels([withChange, direct, earlier], onward)
    expect(joined.map((journey) => journey.trains[0].trainNumber)).toEqual([155, 157, 101])
  })
})

describe("searchViaOnRailApi", () => {
  const realFetch = globalThis.fetch
  const search = {
    fromStation: NAHARIYA,
    toStation: JERUSALEM,
    date: DATE,
    hour: "21:00",
    scheduleType: "ByDeparture" as const,
    languageId: "Hebrew",
  }
  // The first leg arrives late enough that a connection after midnight is possible.
  const lateArrival = travel({ ...train(199, NAHARIYA, SAVIDOR, "22:00", "23:40"), arrivalTime: `${DATE}T23:40:00` })
  const nextDayDeparture = {
    ...travel(train(901, SAVIDOR, JERUSALEM, "00:00", "00:40")),
    departureTime: "2026-09-15T00:10:00",
    arrivalTime: "2026-09-15T00:50:00",
  }
  nextDayDeparture.trains[0] = {
    ...nextDayDeparture.trains[0],
    departureTime: "2026-09-15T00:10:00",
    arrivalTime: "2026-09-15T00:50:00",
  }

  let requests: { fromStation: number; toStation: number; date: string }[] = []
  let answer: (body: { fromStation: number; toStation: number; date: string }) => Promise<Response>

  beforeEach(() => {
    requests = []
    process.env.RAIL_URL = "https://rail-api.rail.co.il"
    process.env.RAIL_API_KEY = "key"
    globalThis.fetch = mock((_url: string | URL | Request, init?: RequestInit) => {
      const body = JSON.parse(String(init?.body))
      requests.push(body)
      return answer(body)
    }) as typeof fetch
  })

  afterEach(() => {
    globalThis.fetch = realFetch
  })

  const travels = (items: RailApiRouteItem[]) => Response.json({ result: { travels: items } })

  test("looks in the next day's timetable alongside the two legs, not after them", async () => {
    let releaseLegs = () => {}
    const legsHeld = new Promise<void>((resolve) => (releaseLegs = resolve))
    answer = async (body) => {
      if (body.date !== DATE) return travels([nextDayDeparture])
      await legsHeld
      return travels(body.toStation === SAVIDOR ? [lateArrival] : [])
    }

    const result = searchViaOnRailApi(search, SAVIDOR)
    await Bun.sleep(5)
    expect(requests).toHaveLength(3)
    releaseLegs()

    const joined = (await result).result.travels
    expect(joined.map(trainNumbers)).toEqual([[199, 901]])
  })

  test("a failed next-day lookup leaves out the connections after midnight instead of failing the search", async () => {
    answer = async (body) => {
      if (body.date !== DATE) return Response.json({ error: "down" }, { status: 400 })
      return travels(body.toStation === SAVIDOR ? [lateArrival] : [travel(train(501, SAVIDOR, JERUSALEM, "23:50", "23:59"))])
    }

    const joined = (await searchViaOnRailApi(search, SAVIDOR)).result.travels
    expect(joined.map(trainNumbers)).toEqual([[199, 501]])
  })

  test("a search before the evening skips the next day's timetable", async () => {
    answer = async (body) =>
      travels(body.toStation === SAVIDOR ? [lateArrival] : [travel(train(501, SAVIDOR, JERUSALEM, "23:50", "23:59"))])

    await searchViaOnRailApi({ ...search, hour: "08:00" }, SAVIDOR)
    expect(requests.map((request) => request.date)).toEqual([DATE, DATE])
  })

  test("asks the rail API at noon, and answers with the asked hour's startFromIndex", async () => {
    const early = travel(train(101, NAHARIYA, SAVIDOR, "06:00", "07:40"))
    answer = async (body) =>
      travels(
        body.toStation === SAVIDOR
          ? [early, lateArrival]
          : [travel(train(401, SAVIDOR, JERUSALEM, "07:50", "08:30")), travel(train(501, SAVIDOR, JERUSALEM, "23:50", "23:59"))],
      )

    const result = await searchViaOnRailApi(search, SAVIDOR)
    expect(requests.filter((request) => request.date === DATE).map((request) => (request as any).hour)).toEqual([
      "12:00",
      "12:00",
    ])
    expect(result.result.travels.map(trainNumbers)).toEqual([
      [101, 401],
      [199, 501],
    ])
    // Asked at 21:00: the journey before the first leaving after it.
    expect(result.result.startFromIndex).toBe(0)
  })

  test("a failed leg still fails the search", async () => {
    answer = async (body) => {
      if (body.fromStation === SAVIDOR && body.date === DATE) return Response.json({ error: "down" }, { status: 400 })
      return travels([])
    }

    await expect(searchViaOnRailApi(search, SAVIDOR)).rejects.toThrow("responded with 400")
  })
})
