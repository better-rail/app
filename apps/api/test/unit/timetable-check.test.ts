import { describe, expect, test } from "bun:test"

import type { DayTrips, TripData } from "../../src/requests/gtfs-route-api"
import {
  type Pair,
  type TimetableCheck,
  type TimetableDetails,
  carryDelays,
  checkResponse,
  compareLeg,
  coverTrips,
  legStops,
  replacementFor,
  runTimetableCheck,
  trainCars,
} from "../../src/service-status/timetable"
import { deriveStationDepartures } from "../../src/status/departures"
import { deriveServiceStatus } from "../../src/status/service-status"
import type { RailApiGetRoutesResult, Train } from "../../src/types/rail-response"
import { parseOffsetSec, toEpochMs } from "../../src/utils/gtfs-time"

const DATE = "2026-09-14"
const ts = (clock: string, date = DATE) => toEpochMs(date, parseOffsetSec(clock))
const iso = (clock: string, date = DATE) => `${date}T${clock}:00`

/** [railId, "HH:MM"] pairs → a trip; arrival == departure at every stop. */
const trip = (trainNumber: number, stops: [number, string][], date = DATE): TripData => ({
  tripKey: `${date}#trip-${trainNumber}`,
  trainNumber,
  routeId: "r",
  stops: stops.map(([railId, clock]) => ({ railId, platform: 1, arrTs: ts(clock, date), depTs: ts(clock, date) })),
})

// Binyamina – Ashkelon (line 2) between Herzliya and Ashkelon.
const line2Train = (n: number, dep: string, date = DATE) =>
  trip(
    n,
    [
      [3500, dep],
      [3700, add(dep, 10)],
      [4600, add(dep, 14)],
      [4900, add(dep, 20)],
      [5000, add(dep, 35)],
      [5200, add(dep, 45)],
      [5800, add(dep, 65)],
      [5900, add(dep, 80)],
    ],
    date,
  )

// Hadera West – Jerusalem (line 7), a train from Herzliya.
const line7Train = (n: number, dep: string) =>
  trip(n, [
    [3500, dep],
    [3700, add(dep, 10)],
    [4600, add(dep, 14)],
    [4900, add(dep, 20)],
    [8600, add(dep, 30)],
    [680, add(dep, 60)],
  ])

function add(clock: string, minutes: number): string {
  const total = parseOffsetSec(clock) / 60 + minutes
  return `${String(Math.floor(total / 60) % 24).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`
}

/** A search result leg as Israel Railways returns it, from a trip (or a variation of it). */
const legOf = (t: TripData, pair: Pair, overrides: Partial<Train> = {}): Train => {
  const at = t.stops.findIndex((s) => s.railId === pair.from)
  const to = t.stops.findIndex((s) => s.railId === pair.to)
  const clock = (ms: number) => new Date(ms).toISOString().slice(11, 16)
  return {
    trainNumber: t.trainNumber,
    orignStation: pair.from,
    destinationStation: pair.to,
    originPlatform: 1,
    destPlatform: 1,
    freeSeats: 0,
    departureTime: new Date(t.stops[at].depTs).toISOString().slice(0, 19),
    arrivalTime: new Date(t.stops[to].arrTs).toISOString().slice(0, 19),
    stopStations: [],
    handicap: 0,
    crowded: 0,
    trainPosition: null,
    routeStations: t.stops.map((s) => ({ stationId: s.railId, arrivalTime: clock(s.arrTs), crowded: 0, platform: 1 })),
    ...overrides,
  }
}

const response = (legs: Train[], messages: unknown[] = []): RailApiGetRoutesResult => ({
  result: {
    travels: legs.map((leg) => ({
      departureTime: leg.departureTime,
      arrivalTime: leg.arrivalTime,
      freeSeats: 0,
      travelMessages: messages,
      trains: [leg],
    })),
  },
})

const PAIR: Pair = { from: 3700, to: 4600 }

describe("coverTrips", () => {
  test("picks the fewest pairs that see every trip, largest first", () => {
    const trips = [
      line2Train(230, "08:00"),
      line2Train(232, "08:30"),
      line7Train(704, "08:10"),
      trip(9001, [
        [7300, "08:00"],
        [7500, "08:40"],
      ]),
    ]
    const cover = coverTrips(trips)
    expect(cover).toHaveLength(2)
    expect(cover[0].trips).toHaveLength(3)
    expect(cover[1]).toMatchObject({ pair: { from: 7300, to: 7500 } })
    expect(cover[1].trips.map((t) => t.trainNumber)).toEqual([9001])
    expect(coverTrips([])).toEqual([])
  })
})

describe("legStops", () => {
  test("turns the route's clock times into stops, rolling over midnight", () => {
    const leg = legOf(line2Train(7159, "23:30"), PAIR)
    const stops = legStops(leg, DATE)
    expect(stops).toHaveLength(8)
    expect(new Date(stops[0].arrTs).toISOString()).toBe("2026-09-14T23:30:00.000Z")
    expect(new Date(stops[7].arrTs).toISOString()).toBe("2026-09-15T00:50:00.000Z")
  })
})

describe("compareLeg", () => {
  const t = line2Train(230, "08:00")

  test("the same route says nothing", () => {
    expect(compareLeg(t, legOf(t, PAIR))).toBeUndefined()
  })

  test("a stop gone from the route is skipped; a route ending early is curtailed", () => {
    const leg = legOf(t, PAIR)
    leg.routeStations = leg.routeStations.filter((s) => s.stationId !== 5000 && s.stationId !== 5200)
    expect(compareLeg(t, leg)).toEqual({ skipped: [5000, 5200] })

    const short = legOf(t, PAIR)
    short.routeStations = short.routeStations.slice(0, -1)
    expect(compareLeg(t, short)).toEqual({ curtailedTo: 5800 })
  })

  test("a route starting further on gives the time it starts, on the right day", () => {
    const leg = legOf(t, PAIR)
    leg.routeStations = leg.routeStations.slice(1)
    const [first] = leg.routeStations
    const planned = t.stops[1]
    const clock = (ts: number) => new Date(ts).toISOString().slice(11, 16)
    first.arrivalTime = clock(planned.depTs - 7 * 60_000)
    expect(compareLeg(t, leg)).toEqual({ skipped: [t.stops[0].railId], startTs: planned.depTs - 7 * 60_000 })

    const night = line2Train(7159, "23:55")
    const late = legOf(night, PAIR)
    late.routeStations = late.routeStations.slice(1)
    expect(compareLeg(night, late)?.startTs).toBe(night.stops[1].depTs)
  })

  test("a route with a station the schedule lacks is a mismatch, not a disruption", () => {
    const leg = legOf(t, PAIR)
    leg.routeStations.push({ stationId: 1600, arrivalTime: "10:00", crowded: 0, platform: 1 })
    expect(compareLeg(t, leg)).toBeUndefined()
  })

  test("Israel Railways' delay is kept for the record", () => {
    expect(compareLeg(t, legOf(t, PAIR, { trainPosition: { calcDiffMinutes: 7 } }))).toEqual({ delayMin: 7 })
  })
})

describe("checkResponse", () => {
  const a = line2Train(230, "08:00")
  const b = line2Train(232, "08:30")
  const c = line2Train(234, "09:00")

  test("a scheduled train the timetable does not list is cancelled; one it lists is confirmed", () => {
    const result = checkResponse(PAIR, DATE, [a, b, c], [a, b, c], response([legOf(a, PAIR), legOf(c, PAIR)]))
    expect(result.trusted).toBe(true)
    expect(result.confirmed).toBe(2)
    expect(result.trains).toEqual({ [b.tripKey]: { cancelled: true } })
    expect(result.extras).toEqual([])
  })

  test("the same number at another time does not count, across service dates", () => {
    // Train 230 of the previous service date leaving after midnight is that date's trip, not today's.
    const yesterday = line2Train(230, "23:55", "2026-09-13")
    const today = line2Train(230, "08:00")
    const legYesterday = legOf(yesterday, PAIR)
    const result = checkResponse(PAIR, DATE, [today], [yesterday, today], response([legYesterday]))
    expect(result.trains).toEqual({ [today.tripKey]: { cancelled: true } })
    expect(result.extras).toEqual([])
  })

  test("a train the schedule has no trip for is extra, when it leaves within the window", () => {
    const extra = line2Train(9876, "08:45")
    const result = checkResponse(PAIR, DATE, [a], [a], response([legOf(a, PAIR), legOf(extra, PAIR)]))
    expect(result.extras).toHaveLength(1)
    expect(result.extras[0]).toMatchObject({ trainNumber: 9876, serviceDate: DATE })
    expect(result.extras[0].stops.map((s) => s.railId)).toEqual(extra.stops.map((s) => s.railId))

    const windowed = checkResponse(PAIR, DATE, [a], [a], response([legOf(a, PAIR), legOf(extra, PAIR)]), {
      from: ts("09:30"),
      to: ts("11:00"),
    })
    expect(windowed.extras).toEqual([])
  })

  test("too many missing trains means the schedule is off, and nothing is concluded", () => {
    const expected = [230, 232, 234, 236, 238, 240].map((n, i) => line2Train(n, add("08:00", i * 10)))
    const result = checkResponse(PAIR, DATE, expected, expected, response([legOf(expected[0], PAIR)]))
    expect(result.trusted).toBe(false)
    expect(result.trains).toEqual({})
  })
})

describe("runTimetableCheck", () => {
  test("covers the trains due in the window with as few searches as possible and publishes what differs", async () => {
    const a = line2Train(230, "08:00")
    const b = line2Train(232, "08:30")
    const later = line2Train(260, "13:00") // outside the window
    const jerusalem = line7Train(704, "08:10")
    const yesterday = line2Train(7159, "23:30", "2026-09-13") // still running at 00:10
    const days: Record<string, DayTrips> = {
      "2026-09-13": new Map([[yesterday.tripKey, yesterday]]),
      [DATE]: new Map([a, b, later, jerusalem].map((t) => [t.tripKey, t])),
      "2026-09-15": new Map(),
    }
    const searches: { pair: Pair; date: string; hour: string }[] = []
    let written: TimetableCheck | undefined

    const check = await runTimetableCheck({
      feedId: async () => "66",
      loadTrips: async (_feedId, date) => days[date] ?? new Map(),
      nowNaiveMs: () => ts("08:05"),
      nowRealMs: () => 1_000,
      search: async (pair, date, hour) => {
        searches.push({ pair, date, hour })
        // Train 232 has gone; 704 runs; nothing else.
        const calls = [a, jerusalem].filter((t) => t.stops.some((stop) => stop.railId === pair.from))
        return response(calls.map((t) => legOf(t, pair)))
      },
      write: async (c) => {
        written = c
      },
    })

    expect(check).not.toBeNull()
    // Every train due leaves Herzliya for Savidor: one search, from the earliest of them. The one missing from it is
    // looked for at both ends of its route before it counts as cancelled.
    expect(searches).toEqual([
      { pair: { from: 3500, to: 3700 }, date: DATE, hour: "08:00" },
      { pair: { from: 3500, to: 3700 }, date: DATE, hour: "08:30" },
      { pair: { from: 5800, to: 5900 }, date: DATE, hour: "09:35" },
    ])
    expect(check?.scheduled).toBe(3)
    expect(check?.confirmed).toBe(2)
    expect(check?.trains).toEqual({ [b.tripKey]: { cancelled: true } })
    expect(check?.window).toEqual({ from: iso("07:35"), to: iso("10:05") })
    expect(written).toBe(check)
  })

  test("a failed search leaves its trains unjudged", async () => {
    const a = line2Train(230, "08:00")
    const check = await runTimetableCheck({
      feedId: async () => "66",
      loadTrips: async (_feedId, date) => (date === DATE ? new Map([[a.tripKey, a]]) : new Map()),
      nowNaiveMs: () => ts("08:05"),
      nowRealMs: () => 1_000,
      search: async () => {
        throw new Error("HTTP 500")
      },
      write: async () => undefined,
    })
    expect(check).toMatchObject({ requests: 1, trusted: 0, scheduled: 1, confirmed: 0, trains: {}, extras: [] })
    expect(check?.unchecked).toEqual([a.tripKey])
  })
})

// 24/12/2026: 121 ended in Haifa Center, and 8121 ran from Hof HaCarmel in its place, on to Modi'in.
const train121 = trip(121, [
  [1600, "14:46"],
  [1500, "14:53"],
  [1220, "15:14"],
  [2100, "15:23"],
  [2200, "15:28"],
  [2300, "15:34"],
  [2800, "15:53"],
  [3700, "16:29"],
  [4600, "16:32"],
  [8600, "16:48"],
])
const train8121 = trip(8121, [
  [2300, "15:36"],
  [2800, "15:53"],
  [3700, "16:29"],
  [4600, "16:32"],
  [8600, "16:48"],
  [300, "17:02"],
  [400, "17:10"],
])
const asExtra = (t: TripData) => ({ trainNumber: t.trainNumber, serviceDate: DATE, stops: t.stops })

/** Israel Railways' search over `running`: the trains that call at both stations, in that order. */
const searchOver = (running: TripData[]) => async (pair: Pair) =>
  response(
    running
      .filter((t) => {
        const ids = t.stops.map((s) => s.railId)
        return ids.includes(pair.from) && ids.indexOf(pair.to) > ids.indexOf(pair.from)
      })
      .map((t) => legOf(t, pair)),
  )

const runCheck = (scheduled: TripData[], search: (pair: Pair) => Promise<RailApiGetRoutesResult>, now = "16:12") =>
  runTimetableCheck({
    feedId: async () => "66",
    loadTrips: async (_feedId, date) => (date === DATE ? new Map(scheduled.map((t) => [t.tripKey, t])) : new Map()),
    nowNaiveMs: () => ts(now),
    nowRealMs: () => NOW_REAL,
    search,
    write: async () => undefined,
  })

describe("a train cancelled on part of its route", () => {
  const only = (t: TripData, from: number, to: number): TripData => ({ ...t, stops: t.stops.slice(from, to) })
  // More trains through Tel Aviv than Haifa, so that is where the check looks
  const others = [line2Train(230, "16:00"), line2Train(232, "16:10")]

  test("is found where it still runs, with the train that replaces it", async () => {
    const running = [only(train121, 0, 4), train8121, ...others]
    // Also once the replacement left too long ago for the list of extra trains
    for (const now of ["15:00", "16:12", "17:00"]) {
      const check = await runCheck([train121, ...others], searchOver(running), now)
      const found = check?.trains[train121.tripKey]
      expect(found).toMatchObject({ curtailedTo: 2100, replacement: { trainNumber: 8121 } })
      expect(found?.cancelled).toBeUndefined()
      expect(check?.unchecked).toEqual([])
    }
  })

  test("is found at the end of its route as well", async () => {
    const check = await runCheck([train121, ...others], searchOver([only(train121, 7, 10), ...others]), "15:00")
    // Whichever stretch was searched, what is missing is the part before Savidor
    expect(check?.trains[train121.tripKey]).toMatchObject({ skipped: [1600, 1500, 1220, 2100, 2200, 2300, 2800] })
  })

  test("is cancelled when it is at neither end, and unjudged when that can't be looked up", async () => {
    const gone = await runCheck([train121, ...others], searchOver(others))
    expect(gone?.trains[train121.tripKey]).toEqual({ cancelled: true })
    const search = searchOver(others)
    const failing = await runCheck([train121, ...others], (pair) =>
      pair.from === 1600 ? Promise.reject(new Error("HTTP 500")) : search(pair),
    )
    expect(failing?.trains).toEqual({})
    expect(failing?.unchecked).toEqual([train121.tripKey])
  })
})

describe("replacementFor", () => {
  const cut = { curtailedTo: 2100 }
  const replaces = (extra: TripData, check: TimetableCheck["trains"][string] = cut) =>
    replacementFor(train121, check, [asExtra(extra)]) !== undefined

  test("needs the number, the times and the stops that were lost", () => {
    expect(replaces(train8121)).toBe(true)
    expect(replaces({ ...train8121, trainNumber: 8123 })).toBe(false)
    const later = train8121.stops.map((s) => ({ ...s, depTs: s.depTs + 30 * 60_000 }))
    expect(replaces({ ...train8121, stops: later })).toBe(false)
    expect(replaces({ ...train8121, stops: train121.stops.slice(0, 4) })).toBe(false)
    expect(replaces(train8121, { delayMin: 3 })).toBe(false)
  })
})

describe("trainCars", () => {
  const wagon = { krsid: 34, shurA2: 3, krsG3: "DD", kvsgkr: "NS83", handicapped: true, bicycle: false }
  const wagons = { totkr: 2, seatplaces: 250, wagons: [wagon, { ...wagon, krsid: 28, shurA2: 2, handicapped: false }] }
  const a = line2Train(230, "08:00")

  test("are listed front first, and not at all until Israel Railways has them", () => {
    expect(trainCars(legOf(a, PAIR, { visaWagonData: wagons }))).toEqual({
      type: "DD",
      count: 2,
      seats: 250,
      cars: [
        { id: 28, position: 2, type: "DD", model: "NS83", accessible: false, bicycle: false },
        { id: 34, position: 3, type: "DD", model: "NS83", accessible: true, bicycle: false },
      ],
    })
    expect(trainCars(legOf(a, PAIR))).toBeUndefined()
    expect(trainCars(legOf(a, PAIR, { visaWagonData: { wagons: [] } }))).toBeUndefined()
  })

  test("are kept per train, an extra one apart from a scheduled one of its number", () => {
    const pair = { from: 3500, to: 3700 }
    const extra = legOf(line2Train(230, "10:00"), pair, { visaWagonData: { ...wagons, totkr: 8 } })
    const result = checkResponse(pair, DATE, [a], [a], response([legOf(a, pair, { visaWagonData: wagons }), extra]))
    expect(Object.entries(result.details).map(([key, train]) => [key, train.cars?.count])).toEqual([
      [`${DATE}#230`, 2],
      [`${DATE}#230#extra`, 8],
    ])
  })
})

describe("the details of an extra train", () => {
  const pair = { from: 3500, to: 3700 }
  const scheduled = line2Train(230, "10:00")
  const extra = line2Train(9230, "08:00")
  const leg = legOf(extra, pair, {
    etaDiffTimes: [
      { stationId: 3700, difMin: 2.6 },
      { stationId: 4600, difMin: 0 },
    ],
  })
  const inWindow = (from: number) =>
    checkResponse(pair, DATE, [scheduled], [scheduled], response([legOf(scheduled, pair), leg]), { from, to: ts("12:00") })

  test("go on after the check itself has dropped it, until it arrives", () => {
    const listed = (from: number) => {
      const result = inWindow(from)
      return [result.extras.length, result.runningExtras.length, `${DATE}#9230#extra` in result.details]
    }
    expect(listed(ts("08:00"))).toEqual([1, 1, true])
    expect(listed(ts("08:01"))).toEqual([0, 1, true])
    expect(listed(extra.stops[extra.stops.length - 1].arrTs + 60_000)).toEqual([0, 0, false])
  })

  test("have its platforms and delays; a scheduled train's delays are left to the live feed", () => {
    const { details } = inWindow(ts("08:00"))
    expect(details[`${DATE}#9230#extra`]).toMatchObject({ platforms: { 3500: 1 }, delays: { 3700: 3, 4600: 0 } })
    expect(details[`${DATE}#230`].delays).toBeUndefined()
  })

  test("keep the delays of the stations behind it from the checks before", () => {
    const details = (delays: Record<number, number>): TimetableDetails => ({
      updatedAt: 1,
      trains: { a: { platforms: {}, delays }, b: { platforms: {} } },
      extras: [],
    })
    const carried = carryDelays(details({ 3500: 1, 3700: 2 }), details({ 3700: 4, 4600: 5 }))
    expect(carried.trains.a.delays).toEqual({ 3500: 1, 3700: 4, 4600: 5 })
    expect(carried.trains.b.delays).toBeUndefined()
    expect(carryDelays(null, details({ 3700: 4 })).trains.a.delays).toEqual({ 3700: 4 })
  })
})

// --- laid over the status ---------------------------------------------------------------

const NOW_REAL = Date.parse("2026-09-14T09:00:00+03:00")

const timetable = (
  trains: TimetableCheck["trains"],
  extras: TimetableCheck["extras"] = [],
  updatedAt = NOW_REAL,
): TimetableCheck => ({
  updatedAt,
  feedId: "66",
  window: { from: iso("08:30"), to: iso("11:00") },
  requests: 1,
  trusted: 1,
  scheduled: 2,
  confirmed: 1,
  trains,
  unchecked: [],
  extras,
  messages: [],
})

const derive = (trips: TripData[], check: TimetableCheck | null) =>
  deriveServiceStatus({
    trips: new Map(trips.map((t) => [t.tripKey, t])),
    snapshot: null,
    timetable: check,
    nowNaiveMs: ts("09:00"),
    nowRealMs: NOW_REAL,
    serviceDate: DATE,
  })

describe("deriveServiceStatus with the timetable check", () => {
  test("a train missing from the timetable is a cancellation, even with no live feed", () => {
    const a = line2Train(230, "08:30")
    const b = line2Train(232, "08:50")
    const status = derive([a, b], timetable({ [b.tripKey]: { cancelled: true } }))
    const line = status.lines.find((l) => l.lineId === "2")!
    expect(line.level).toBe("severeDelays")
    expect(line.disruptions.map((d) => d.kind)).toEqual(["cancellations"])
    expect(line.disruptions[0].trains.map((t) => t.trainNumber)).toEqual([232])
    expect(line.trains).toMatchObject({ active: 2, cancelled: 1 })
    expect(status.realtime.available).toBe(false)
    expect(status.timetable).toEqual({ checkedAt: new Date(NOW_REAL).toISOString(), available: true })
  })

  test("stops gone from the timetable are skipped, an early end is a curtailment", () => {
    const a = line2Train(230, "08:30")
    const b = line2Train(232, "08:50")
    const status = derive([a, b], timetable({ [a.tripKey]: { skipped: [5000] }, [b.tripKey]: { curtailedTo: 5800 } }))
    const line = status.lines.find((l) => l.lineId === "2")!
    expect(line.disruptions.map((d) => [d.kind, d.section?.stationIds])).toEqual([
      ["skippedStops", ["5900"]],
      ["skippedStops", ["5000"]],
    ])
    // A lone train ending early is that train's trouble, not a closed stretch
    expect(line.disruptions.map((d) => [d.partlyCancelled, d.level])).toEqual([
      [true, "severeDelays"],
      [undefined, "minorDelays"],
    ])
  })

  const status121 = (check: TimetableCheck["trains"][string], extras = [asExtra(train8121)], now = "16:12") =>
    deriveServiceStatus({
      trips: new Map([[train121.tripKey, train121]]),
      snapshot: null,
      timetable: timetable({ [train121.tripKey]: check }, extras),
      nowNaiveMs: ts(now),
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
    }).lines.find((l) => l.lineId === "1")!

  test("a partly cancelled train and its replacement are one disruption, naming the stations left without either", () => {
    const line = status121({ curtailedTo: 2100, replacement: asExtra(train8121) })
    expect(line.level).toBe("minorDelays")
    expect(line.trains.cancelled).toBe(0)
    expect(line.disruptions).toHaveLength(1)
    expect(line.disruptions[0]).toMatchObject({
      kind: "skippedStops",
      partlyCancelled: true,
      section: { stationIds: ["2200"] },
      trains: [
        {
          trainNumber: 121,
          status: "curtailed",
          actualDestinationStationId: "2100",
          skippedStationIds: ["2200"],
          notRunning: { fromStationId: "2100", toStationId: "2300" },
          replacement: {
            trainNumber: 8121,
            originStationId: "2300",
            destinationStationId: "400",
            departureTime: iso("15:36"),
          },
        },
      ],
    })
    expect(line.disruptions[0].trains[0].nextStationId).toBeUndefined()
  })

  test("the line still runs while the replacement does, past the scheduled train's arrival", () => {
    const check = { curtailedTo: 2100, replacement: asExtra(train8121) }
    expect(status121(check, undefined, "16:55")).toMatchObject({ level: "minorDelays", trains: { active: 1 } })
    expect(status121(check, undefined, "17:11").level).toBe("noService")
  })

  test("without a replacement it is severe, and every station it no longer reaches is named", () => {
    const line = status121({ curtailedTo: 2100 }, [])
    expect(line.level).toBe("severeDelays")
    expect(line.disruptions[0].section?.stationIds).toEqual(["2200", "2300", "2800", "3700", "4600", "8600"])
    expect(line.disruptions[0].trains[0].notRunning).toEqual({ fromStationId: "2100", toStationId: "8600" })
  })

  test("a cancelled train replaced at every stop leaves the service good", () => {
    const whole = { ...train121, trainNumber: 8121 }
    const line = status121({ cancelled: true, replacement: asExtra(whole) }, [asExtra(whole)])
    expect(line.level).toBe("goodService")
    expect(line.disruptions).toHaveLength(1)
    expect(line.disruptions[0]).toMatchObject({ partlyCancelled: true, section: null })
    expect(line.disruptions[0].trains[0]).toMatchObject({ status: "cancelled", replacement: { trainNumber: 8121 } })
  })

  test("station boards show each of the two where it runs, and the cancellation where neither does", () => {
    const board = (stationId: string) =>
      deriveStationDepartures({
        trips: new Map([[train121.tripKey, train121]]),
        stationId,
        snapshot: null,
        timetable: timetable({ [train121.tripKey]: { curtailedTo: 2100, replacement: asExtra(train8121) } }),
        nowNaiveMs: ts("14:40"),
        nowRealMs: NOW_REAL,
      }).lines.flatMap((l) =>
        l.directions.flatMap((d) => d.trains.map((t) => [t.trainNumber, t.cancelled, t.destinationStationId])),
      )
    expect(board("1500")).toEqual([[121, false, "2100"]])
    expect(board("2100")).toEqual([[121, true, "8600"]])
    expect(board("2200")).toEqual([[121, true, "8600"]])
    expect(board("2300")).toEqual([[8121, false, "400"]])
    expect(board("8600")).toEqual([[8121, false, "400"]])
  })

  test("an extra train is shown on its line without changing its level", () => {
    const a = line2Train(230, "08:30")
    const extra = line2Train(9876, "08:40")
    const status = derive([a], timetable({}, [{ trainNumber: 9876, serviceDate: DATE, stops: extra.stops }]))
    const line = status.lines.find((l) => l.lineId === "2")!
    expect(line.level).toBe("goodService")
    expect(line.disruptions).toHaveLength(1)
    expect(line.disruptions[0]).toMatchObject({ kind: "extraTrains", level: "goodService", source: "timetable" })
    expect(line.disruptions[0].trains[0]).toMatchObject({ trainNumber: 9876, status: "added", originStationId: "3500" })
    expect(line.trains.active).toBe(2)
  })

  test("a stale check is ignored, and the line is unknown again", () => {
    const a = line2Train(230, "08:30")
    const status = derive([a], timetable({ [a.tripKey]: { cancelled: true } }, [], NOW_REAL - 3_600_000))
    const line = status.lines.find((l) => l.lineId === "2")!
    expect(line.level).toBe("unknown")
    expect(status.timetable.available).toBe(false)
  })

  test("a line is good service only when the timetable could look up its trains", () => {
    const a = line2Train(230, "08:30")
    const b = line2Train(232, "08:50")
    const partial = { ...timetable({}), requests: 2, unchecked: [b.tripKey] }
    expect(derive([a, b], partial).lines.find((l) => l.lineId === "2")?.level).toBe("unknown")
  })

  test("a stale SIRI snapshot's delays are left out while the timetable stands in", () => {
    const a = line2Train(230, "08:30")
    const status = deriveServiceStatus({
      trips: new Map([[a.tripKey, a]]),
      snapshot: {
        updatedAt: NOW_REAL - 2 * 60 * 60_000,
        feedId: "1",
        trains: { [`${DATE}#230`]: { routeId: "r", latestDelayMin: 30, stations: {}, cancelled: true } },
      },
      timetable: timetable({}),
      nowNaiveMs: ts("09:00"),
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
    })
    expect(status.lines.find((l) => l.lineId === "2")?.level).toBe("goodService")
  })
})
