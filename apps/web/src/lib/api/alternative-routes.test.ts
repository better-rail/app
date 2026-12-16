import { afterEach, describe, expect, test } from "bun:test"
import {
  alternativeHeader,
  alternativeStationLabels,
  askedRoutes,
  formatAlternativeTravels,
  groupRouteList,
  mergeAlternativeRoutes,
  replacedStations,
} from "./alternative-routes"
import { searchRoutes } from "./find-routes"
import { formatTravels, isDifferentHour, isSlowTrain } from "./route-format"
import { parseNaive } from "@/lib/time"
import type { ApiAlternativeTravels, ApiTravel } from "./types"

const train = (number: number, from: number, to: number, dep: string, arr: string) => ({
  trainNumber: number,
  orignStation: from,
  destinationStation: to,
  originPlatform: 1,
  destPlatform: 2,
  freeSeats: 0,
  departureTime: dep,
  arrivalTime: arr,
  stopStations: [],
  handicap: 0,
  crowded: 0,
  trainPosition: null,
  routeStations: [
    { stationId: from, arrivalTime: dep.slice(11, 16), crowded: 0, platform: 1 },
    { stationId: to, arrivalTime: arr.slice(11, 16), crowded: 0, platform: 2 },
  ],
})

const travel = (trains: ApiTravel["trains"]): ApiTravel => ({
  departureTime: trains[0].departureTime,
  arrivalTime: trains[trains.length - 1].arrivalTime,
  freeSeats: 0,
  travelMessages: [],
  trains,
})

// Hadera West → Tel Aviv HaShalom on 2026-12-09: the 00:05, then nothing until 04:01. Savidor stays open all night.
const HADERA_WEST = 3100
const SAVIDOR = 3700
const HASHALOM = 4600
const DATE = "2026-12-09"
const asked = { originId: String(HADERA_WEST), destinationId: String(HASHALOM) }

const askedTravels = [
  travel([train(101, HADERA_WEST, HASHALOM, "2026-12-09T00:05:00", "2026-12-09T00:50:00")]),
  travel([train(105, HADERA_WEST, HASHALOM, "2026-12-09T04:01:00", "2026-12-09T04:46:00")]),
]

const nightTravels = (): ApiAlternativeTravels => ({
  fromStation: HADERA_WEST,
  toStation: SAVIDOR,
  travels: [
    travel([train(901, HADERA_WEST, SAVIDOR, "2026-12-09T01:01:00", "2026-12-09T01:40:00")]),
    travel([train(902, HADERA_WEST, SAVIDOR, "2026-12-09T02:01:00", "2026-12-09T02:40:00")]),
    travel([train(903, HADERA_WEST, SAVIDOR, "2026-12-09T03:01:00", "2026-12-09T03:40:00")]),
  ],
})

const departures = (routes: { departureTime: number }[]) => routes.map((route) => route.departureTime)

describe("formatAlternativeTravels", () => {
  test("formats the open station's trips and tags them with its stations", () => {
    const routes = formatAlternativeTravels(nightTravels(), asked, DATE)
    expect(routes.map((route) => route.id)).toEqual(["901", "902", "903"])
    expect(routes.every((route) => route.alternative?.originId === "3100" && route.alternative.destinationId === "3700")).toBe(
      true,
    )
    expect(routes[0].durationMs).toBe(39 * 60_000)
    expect(routes[0].trains[0].destinationStationId).toBe("3700")
  })

  test("gives no duration flags, so the slow-trains filter keeps the gap's trains", () => {
    const alternative = nightTravels()
    // Leaves within the hour of the 01:01 and takes an hour longer: between asked trips it'd be a slow train.
    alternative.travels.push(
      travel([
        train(911, HADERA_WEST, 3300, "2026-12-09T01:10:00", "2026-12-09T01:50:00"),
        train(912, 3300, SAVIDOR, "2026-12-09T02:10:00", "2026-12-09T02:45:00"),
      ]),
    )
    const routes = formatAlternativeTravels(alternative, asked, DATE)
    expect(routes.some((route) => route.isMuchLonger || route.isMuchShorter)).toBe(false)
    // The 02:01 overtakes it, which the slow-trains filter would hide too
    expect(routes.some(isSlowTrain)).toBe(false)
    expect(formatTravels(alternative.travels, DATE).some((route) => route.isMuchLonger)).toBe(true)
  })

  test("is empty without an alternative, or with one the stations of which make no sense", () => {
    expect(formatAlternativeTravels(undefined, asked, DATE)).toEqual([])
    expect(formatAlternativeTravels({ ...nightTravels(), fromStation: 99999 }, asked, DATE)).toEqual([])
    expect(formatAlternativeTravels({ ...nightTravels(), toStation: HADERA_WEST }, asked, DATE)).toEqual([])
    expect(formatAlternativeTravels({ ...nightTravels(), toStation: HASHALOM }, asked, DATE)).toEqual([])
    expect(
      formatAlternativeTravels({ ...nightTravels(), travels: undefined } as unknown as ApiAlternativeTravels, asked, DATE),
    ).toEqual([])
  })
})

describe("mergeAlternativeRoutes", () => {
  const routes = formatTravels(askedTravels, DATE)
  const alternative = formatAlternativeTravels(nightTravels(), asked, DATE)

  test("lists the asked and the alternative trips together by departure", () => {
    const merged = mergeAlternativeRoutes(routes, alternative)
    expect(merged.map((route) => route.id)).toEqual(["101", "901", "902", "903", "105"])
    expect(departures(merged)).toEqual([...departures(merged)].sort((a, b) => a - b))
    expect(askedRoutes(merged)).toEqual(routes)
  })

  test("keeps the asked trip when an alternative one has its id", () => {
    const clash = { ...alternative[0], id: "101" }
    const merged = mergeAlternativeRoutes(routes, [clash, alternative[1]])
    expect(merged.map((route) => route.id)).toEqual(["101", "902", "105"])
    expect(merged[0].alternative).toBeUndefined()
  })

  test("leaves the asked trips alone when there are no alternative ones", () => {
    expect(mergeAlternativeRoutes(routes, [])).toBe(routes)
  })

  const trainNumbers = (merged: { trains: { trainNumber: number }[] }[]) =>
    merged.map((route) => route.trains.map((train) => train.trainNumber).join("+"))

  // The night's fourth train: at Savidor at 04:32, where the trip to HaShalom on it goes on at 05:10 (as on 2026-12-17)
  const lastNightTrain = train(904, HADERA_WEST, SAVIDOR, "2026-12-09T04:01:00", "2026-12-09T04:32:00")
  const throughNight = () => {
    const night = nightTravels()
    night.travels.push(travel([lastNightTrain]))
    return formatAlternativeTravels(night, asked, DATE)
  }

  test("keeps a run whole when an asked trip rides one of its trains", () => {
    const lastTrain = formatTravels(
      [
        askedTravels[0],
        travel([lastNightTrain, train(501, SAVIDOR, HASHALOM, "2026-12-09T05:10:00", "2026-12-09T05:12:00")]),
        travel([train(107, HADERA_WEST, HASHALOM, "2026-12-09T04:55:00", "2026-12-09T05:41:00")]),
      ],
      DATE,
    )
    const merged = mergeAlternativeRoutes(lastTrain, throughNight())
    expect(trainNumbers(merged)).toEqual(["101", "901", "902", "903", "904", "904+501", "107"])
    expect(groupRouteList(merged).map((entry) => entry.kind)).toEqual(["route", "alternative", "route", "route"])

    // Leaves at 03:01 and rides the 04:01 too: it follows the run, not its own train
    const middleTrain = formatTravels(
      [
        askedTravels[0],
        travel([
          train(903, HADERA_WEST, 2800, "2026-12-09T03:01:00", "2026-12-09T03:20:00"),
          train(904, 2800, SAVIDOR, "2026-12-09T04:20:00", "2026-12-09T04:32:00"),
          train(613, SAVIDOR, HASHALOM, "2026-12-09T05:56:00", "2026-12-09T05:58:00"),
        ]),
      ],
      DATE,
    )
    expect(trainNumbers(mergeAlternativeRoutes(middleTrain, throughNight()))).toEqual([
      "101",
      "901",
      "902",
      "903",
      "904",
      "903+904+613",
    ])
  })

  test("still ends a run at a train of the asked station's own", () => {
    const own = formatTravels([travel([train(103, HADERA_WEST, HASHALOM, "2026-12-09T02:30:00", "2026-12-09T03:06:00")])], DATE)
    const merged = mergeAlternativeRoutes(own, throughNight())
    expect(trainNumbers(merged)).toEqual(["901", "902", "103", "903", "904"])
    expect(groupRouteList(merged).map((entry) => entry.kind)).toEqual(["alternative", "route", "alternative"])
  })

  test("puts the open station's trip first on a tie", () => {
    const tie = formatTravels([travel([train(105, HADERA_WEST, HASHALOM, "2026-12-09T03:01:00", "2026-12-09T03:46:00")])], DATE)
    expect(trainNumbers(mergeAlternativeRoutes(tie, alternative))).toEqual(["901", "902", "903", "105"])
  })

  test("doesn't let the alternative trips change the asked ones' flags", () => {
    const merged = mergeAlternativeRoutes(routes, alternative)
    expect(merged.some(isSlowTrain)).toBe(false)
    expect(askedRoutes(merged).map((route) => route.overtakenBy)).toEqual([undefined, undefined])
  })
})

describe("groupRouteList", () => {
  test("puts each run of alternative trips in one entry, between the asked ones", () => {
    const merged = mergeAlternativeRoutes(
      formatTravels(askedTravels, DATE),
      formatAlternativeTravels(nightTravels(), asked, DATE),
    )
    const entries = groupRouteList(merged)
    expect(entries.map((entry) => entry.kind)).toEqual(["route", "alternative", "route"])
    const group = entries[1]
    expect(group.kind === "alternative" && group.routes.map((route) => route.id)).toEqual(["901", "902", "903"])
    expect(group.kind === "alternative" && group.stations).toEqual({ originId: "3100", destinationId: "3700" })
  })

  test("starts a new group after an asked trip, and for other stations", () => {
    const [first, second, third] = formatAlternativeTravels(nightTravels(), asked, DATE)
    const [early] = formatTravels(askedTravels, DATE)
    const other = { ...third, alternative: { originId: "3100", destinationId: "2100" } }
    const entries = groupRouteList([first, early, second, other])
    expect(entries.map((entry) => (entry.kind === "route" ? entry.route.id : entry.routes.map((route) => route.id)))).toEqual([
      ["901"],
      "101",
      ["902"],
      ["903"],
    ])
    expect(groupRouteList([])).toEqual([])
  })
})

describe("alternativeHeader", () => {
  // HaShalom → Hadera West runs from Savidor; Hadera West → HaShalom to it; HaShalom → Bat Galim between Savidor and HaShmona.
  const fromHaShalom = { originId: "4600", destinationId: "3100" }
  const fromSavidor = { originId: "3700", destinationId: "3100" }
  const toBatGalim = { originId: "4600", destinationId: "2200" }
  const savidorToHaShmona = { originId: "3700", destinationId: "2100" }

  test("tells which asked station is replaced", () => {
    expect(replacedStations(fromHaShalom, fromSavidor)).toBe("origin")
    expect(replacedStations(asked, { originId: "3100", destinationId: "3700" })).toBe("destination")
    expect(replacedStations(toBatGalim, savidorToHaShmona)).toBe("both")
  })

  test("names the open station and the closed one", () => {
    expect(alternativeHeader("en", fromHaShalom, fromSavidor)).toEqual({
      title: "Trains from Tel Aviv - Savidor Center",
      subtitle: "No trains from Tel Aviv - HaShalom at these hours",
    })
    expect(alternativeHeader("he", fromHaShalom, fromSavidor)).toEqual({
      title: "רכבות מתל אביב - סבידור מרכז",
      subtitle: "אין רכבות מתל אביב - השלום בשעות אלה",
    })
    expect(alternativeHeader("en", asked, { originId: "3100", destinationId: "3700" })).toEqual({
      title: "Trains to Tel Aviv - Savidor Center",
      subtitle: "No trains to Tel Aviv - HaShalom at these hours",
    })
    expect(alternativeHeader("he", asked, { originId: "3100", destinationId: "3700" })).toEqual({
      title: "רכבות לתל אביב - סבידור מרכז",
      subtitle: "אין רכבות לתל אביב - השלום בשעות אלה",
    })
  })

  test("names both open stations when both asked ones are closed", () => {
    expect(alternativeHeader("en", toBatGalim, savidorToHaShmona)).toEqual({
      title: "Trains from Tel Aviv - Savidor Center to Haifa Center - HaShmona",
      subtitle: "No trains between your stations at these hours",
    })
    expect(alternativeHeader("he", toBatGalim, savidorToHaShmona)).toEqual({
      title: "רכבות מתל אביב - סבידור מרכז לחיפה - מרכז השמונה",
      subtitle: "אין רכבות בין התחנות שבחרת בשעות אלה",
    })
  })

  test("labels the side of each card whose station differs", () => {
    expect(alternativeStationLabels("he", fromHaShalom, fromSavidor)).toEqual({ departure: "סבידור מרכז", arrival: undefined })
    expect(alternativeStationLabels("en", asked, { originId: "3100", destinationId: "3700" })).toEqual({
      departure: undefined,
      arrival: "Savidor Center",
    })
    expect(alternativeStationLabels("he", toBatGalim, savidorToHaShmona)).toEqual({
      departure: "סבידור מרכז",
      arrival: "מרכז השמונה",
    })
    expect(alternativeStationLabels("en", toBatGalim, savidorToHaShmona)).toEqual({
      departure: "Savidor Center",
      arrival: "Haifa Center - HaShmona",
    })
  })
})

describe("searchRoutes", () => {
  const realFetch = globalThis.fetch
  afterEach(() => {
    globalThis.fetch = realFetch
  })
  const answer = (result: object) => {
    globalThis.fetch = (async () => Response.json({ result })) as unknown as typeof fetch
  }
  const search = { ...asked, date: DATE, hour: "02:00" }

  test("reads result.alternative into the day's list", async () => {
    answer({ travels: askedTravels, alternative: nightTravels() })
    const { routes, resultType } = await searchRoutes(search)
    expect(resultType).toBe("normal")
    expect(routes.map((route) => [route.id, route.alternative?.destinationId])).toEqual([
      ["101", undefined],
      ["901", "3700"],
      ["902", "3700"],
      ["903", "3700"],
      ["105", undefined],
    ])
  })

  test("lists the asked trips alone when the answer has no alternative", async () => {
    answer({ travels: askedTravels })
    const { routes } = await searchRoutes(search)
    expect(routes.map((route) => route.id)).toEqual(["101", "105"])
  })
})

describe("isDifferentHour with alternative trips", () => {
  const routes = formatTravels(askedTravels, DATE)
  const merged = mergeAlternativeRoutes(routes, formatAlternativeTravels(nightTravels(), asked, DATE))

  test("says nothing when the closest trip is the open station's", () => {
    expect(isDifferentHour(routes, parseNaive("2026-12-09T02:00:00"))).toBe(true)
    expect(isDifferentHour(merged, parseNaive("2026-12-09T02:00:00"))).toBe(false)
  })

  test("still speaks up when the closest is an asked trip far from the hour", () => {
    expect(isDifferentHour(merged, parseNaive("2026-12-09T08:00:00"))).toBe(true)
  })

  test("still speaks up when even the open station's closest trip is far from the hour", () => {
    const [first] = formatAlternativeTravels(nightTravels(), asked, DATE)
    expect(isDifferentHour([first], parseNaive("2026-12-09T05:00:00"))).toBe(true)
  })
})
