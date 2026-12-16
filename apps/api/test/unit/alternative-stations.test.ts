import { describe, expect, test } from "bun:test"
import {
  ALTERNATIVE_GRACE_MS,
  alternativeSearch,
  gapFillingTravels,
  withAlternativeTravels,
  type RailApiGetRoutesResultWithAlternative,
} from "../../src/requests/alternative-stations"
import type { RailApiGetRoutesResult, RailApiRouteItem, Train } from "../../src/types/rail-response"

const DATE = "2026-12-09"
const HADERA_WEST = 3100
const HADERA_EAST = 3900
const SAVIDOR = 3700
const HASHALOM = 4600
const UNIVERSITY = 3600
const HASHMONA = 2100
const BAT_GALIM = 2200

const train = (trainNumber: number, from: number, to: number, departure: string, arrival: string): Train => ({
  trainNumber,
  orignStation: from,
  destinationStation: to,
  originPlatform: 1,
  destPlatform: 1,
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

// Hadera West → Tel Aviv on a weeknight (rail API, 2026-12-09): HaShalom has nothing between 00:05 and 04:01, while
// the night line reaches Savidor every hour. Trains 141 and 9 stop at both stations.
const toHaShalom = [
  travel(train(141, HADERA_WEST, HASHALOM, "00:05", "00:42")),
  travel(train(9, HADERA_WEST, HASHALOM, "04:01", "04:38")),
  travel(train(11, HADERA_WEST, HASHALOM, "04:55", "05:32")),
  travel(train(13, HADERA_WEST, HASHALOM, "05:25", "06:02")),
]
const toSavidor = [
  travel(train(141, HADERA_WEST, SAVIDOR, "00:05", "00:38")),
  travel(train(1, HADERA_WEST, SAVIDOR, "01:01", "01:32")),
  travel(train(3, HADERA_WEST, SAVIDOR, "02:01", "02:32")),
  travel(train(5, HADERA_WEST, SAVIDOR, "03:01", "03:32")),
  travel(train(9, HADERA_WEST, SAVIDOR, "04:01", "04:34")),
  travel(train(11, HADERA_WEST, SAVIDOR, "04:55", "05:28")),
]

const departures = (travels: RailApiRouteItem[]) => travels.map((t) => t.departureTime.slice(11, 16))
const result = (travels: RailApiRouteItem[]): RailApiGetRoutesResult => ({ result: { travels } })
const ok = (travels: RailApiRouteItem[]) => async () => ({ status: 200, body: result(travels) })
const alternativeOf = (reply: { body: unknown }) => (reply.body as RailApiGetRoutesResultWithAlternative).result.alternative

describe("alternativeSearch", () => {
  test("replaces a closed origin, a closed destination, or both", () => {
    expect(alternativeSearch(HASHALOM, HADERA_WEST)).toEqual({ fromStation: SAVIDOR, toStation: HADERA_WEST })
    expect(alternativeSearch(HADERA_WEST, UNIVERSITY)).toEqual({ fromStation: HADERA_WEST, toStation: SAVIDOR })
    expect(alternativeSearch(BAT_GALIM, HASHALOM)).toEqual({ fromStation: HASHMONA, toStation: SAVIDOR })
    expect(alternativeSearch(HADERA_EAST, SAVIDOR)).toEqual({ fromStation: HADERA_WEST, toStation: SAVIDOR })
  })

  test("has none for open stations, or when both stations share the alternative", () => {
    expect(alternativeSearch(HADERA_WEST, SAVIDOR)).toBeUndefined()
    expect(alternativeSearch(HASHALOM, UNIVERSITY)).toBeUndefined()
    expect(alternativeSearch(HASHALOM, SAVIDOR)).toBeUndefined()
  })
})

describe("gapFillingTravels", () => {
  test("adds the trains that leave in the asked station's night gap, without the trains it already has", () => {
    expect(departures(gapFillingTravels(DATE, toHaShalom, toSavidor))).toEqual(["01:01", "02:01", "03:01"])
  })

  test("adds a train the asked station is reached on only after a long wait for a connection", () => {
    // Hadera West → HaShalom (rail API, 2026-12-17): the 04:01 reaches Savidor at 04:32, and the travel to HaShalom
    // waits there 38 minutes for a two-minute ride. The 04:55's connection leaves after 12 minutes.
    const asked = [
      travel(train(137, HADERA_WEST, HASHALOM, "00:05", "00:41")),
      travel(train(5, HADERA_WEST, SAVIDOR, "04:01", "04:32"), train(501, SAVIDOR, HASHALOM, "05:10", "05:12")),
      travel(train(7, HADERA_WEST, SAVIDOR, "04:55", "05:27"), train(429, SAVIDOR, HASHALOM, "05:39", "05:41")),
      travel(train(789, HADERA_WEST, HASHALOM, "05:35", "06:08")),
    ]
    const alternative = [
      travel(train(137, HADERA_WEST, SAVIDOR, "00:05", "00:37")),
      travel(train(139, HADERA_WEST, SAVIDOR, "01:01", "01:32")),
      travel(train(1, HADERA_WEST, SAVIDOR, "02:01", "02:32")),
      travel(train(3, HADERA_WEST, SAVIDOR, "03:01", "03:32")),
      travel(train(5, HADERA_WEST, SAVIDOR, "04:01", "04:32")),
      travel(train(7, HADERA_WEST, SAVIDOR, "04:55", "05:27")),
      travel(train(789, HADERA_WEST, SAVIDOR, "05:35", "06:03")),
    ]
    expect(departures(gapFillingTravels(DATE, asked, alternative))).toEqual(["01:01", "02:01", "03:01", "04:01"])
  })

  test("leaves a long connection's train out when another asked travel on it arrives soon", () => {
    const asked = [
      travel(train(137, HADERA_WEST, HASHALOM, "00:05", "00:41")),
      travel(train(5, HADERA_WEST, SAVIDOR, "04:01", "04:32"), train(501, SAVIDOR, HASHALOM, "05:10", "05:12")),
      travel(train(5, HADERA_WEST, SAVIDOR, "04:01", "04:32"), train(499, SAVIDOR, HASHALOM, "04:40", "04:42")),
    ]
    const alternative = [travel(train(5, HADERA_WEST, SAVIDOR, "04:01", "04:32"))]
    expect(gapFillingTravels(DATE, asked, alternative)).toEqual([])
  })

  test("doesn't add a long connection's train in daytime headways", () => {
    const asked = [
      travel(train(201, HADERA_WEST, HASHALOM, "08:00", "08:37")),
      travel(train(205, HADERA_WEST, SAVIDOR, "08:30", "09:01"), train(601, SAVIDOR, HASHALOM, "09:40", "09:42")),
      travel(train(203, HADERA_WEST, HASHALOM, "09:00", "09:37")),
    ]
    const alternative = [travel(train(205, HADERA_WEST, SAVIDOR, "08:30", "09:01"))]
    expect(gapFillingTravels(DATE, asked, alternative)).toEqual([])
  })

  test("adds nothing in daytime headways", () => {
    const asked = [
      travel(train(201, HADERA_WEST, HASHALOM, "08:00", "08:37")),
      travel(train(203, HADERA_WEST, HASHALOM, "09:00", "09:37")),
    ]
    const alternative = [travel(train(301, HADERA_WEST, SAVIDOR, "08:30", "09:01"))]
    expect(gapFillingTravels(DATE, asked, alternative)).toEqual([])
  })

  test("fills a gap before the first or after the last asked train", () => {
    const asked = [travel(train(201, HASHALOM, HADERA_WEST, "00:57", "01:35"))]
    const alternative = [
      travel(train(2, SAVIDOR, HADERA_WEST, "00:28", "01:00")), // 29 minutes before the asked train
      travel(train(4, SAVIDOR, HADERA_WEST, "01:21", "01:53")),
      travel(train(6, SAVIDOR, HADERA_WEST, "02:21", "02:53")),
    ]
    expect(departures(gapFillingTravels(DATE, asked, alternative))).toEqual(["01:21", "02:21"])
  })

  test("leaves out a train just before the asked station's own, but not one just after its last", () => {
    // Saturday night (2026-12-12): Savidor's first train to Hadera leaves 25 minutes before HaShalom's
    const saturday = [travel(train(501, HASHALOM, HADERA_WEST, "20:13", "20:50"))]
    expect(gapFillingTravels(DATE, saturday, [travel(train(601, SAVIDOR, HADERA_WEST, "19:48", "20:20"))])).toEqual([])
    // Friday (2026-12-11): the last train to Savidor leaves 23 minutes after the last one to HaShalom
    const friday = [travel(train(701, HADERA_WEST, HASHALOM, "14:01", "14:40"))]
    const later = travel(train(703, HADERA_WEST, SAVIDOR, "14:24", "14:56"))
    expect(gapFillingTravels(DATE, friday, [later])).toEqual([later])
  })

  test("counts an own train leaving at the alternative's time as service", () => {
    const asked = [
      travel(train(201, HADERA_WEST, HASHALOM, "08:00", "08:37")),
      travel(train(203, HADERA_WEST, HASHALOM, "09:00", "09:37")),
      travel(train(205, HADERA_WEST, HASHALOM, "10:00", "10:37")),
    ]
    expect(gapFillingTravels(DATE, asked, [travel(train(301, HADERA_WEST, SAVIDOR, "09:00", "09:31"))])).toEqual([])
  })

  test("leaves out the trains of other days", () => {
    const asked = [travel(train(201, HASHALOM, HADERA_WEST, "05:30", "06:08"))]
    const nextDay = { ...travel(train(2, SAVIDOR, HADERA_WEST, "01:21", "01:53")), departureTime: "2026-12-10T01:21:00" }
    expect(gapFillingTravels(DATE, asked, [nextDay])).toEqual([])
  })

  test("adds nothing when the asked station has no train that day, and the answer lists the next one instead", () => {
    // Hadera East on a Friday (rail API, 2026-12-11): the answer is Sunday's trains
    const sunday = { ...travel(train(301, HADERA_EAST, SAVIDOR, "06:32", "07:20")), departureTime: "2026-12-13T06:32:00" }
    expect(gapFillingTravels(DATE, [sunday], toSavidor)).toEqual([])
  })

  test("adds nothing when the asked search found no trains", () => {
    expect(gapFillingTravels(DATE, [], toSavidor)).toEqual([])
  })
})

describe("withAlternativeTravels", () => {
  test("adds the gap-filling travels between the alternative stations", async () => {
    const searched: number[][] = []
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: HASHALOM, date: DATE },
      ok(toHaShalom),
      async (from, to) => {
        searched.push([from, to])
        return result(toSavidor)
      },
    )

    expect(searched).toEqual([[HADERA_WEST, SAVIDOR]])
    expect((reply.body as RailApiGetRoutesResult).result.travels).toEqual(toHaShalom)
    const alternative = alternativeOf(reply)!
    expect(alternative.fromStation).toBe(HADERA_WEST)
    expect(alternative.toStation).toBe(SAVIDOR)
    expect(departures(alternative.travels)).toEqual(["01:01", "02:01", "03:01"])
  })

  test("doesn't search again for stations without an alternative", async () => {
    let searches = 0
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: SAVIDOR, date: DATE },
      ok(toSavidor),
      async () => {
        searches++
        return result([])
      },
    )
    expect(searches).toBe(0)
    expect(alternativeOf(reply)).toBeUndefined()
  })

  test("answers as asked when the alternative search fails", async () => {
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: HASHALOM, date: DATE },
      ok(toHaShalom),
      async () => {
        throw new Error("rail API down")
      },
    )
    expect(reply.status).toBe(200)
    expect(alternativeOf(reply)).toBeUndefined()
  })

  test("answers as asked when the alternative answer is malformed", async () => {
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: HASHALOM, date: DATE },
      ok(toHaShalom),
      async () => ({ result: { travels: [{ departureTime: `${DATE}T02:01:00`, arrivalTime: `${DATE}T02:32:00` }] } }) as never,
    )
    expect(reply.status).toBe(200)
    expect(alternativeOf(reply)).toBeUndefined()
  })

  test("doesn't wait long for a slow alternative search", async () => {
    let aborted = false
    const startedAt = Date.now()
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: HASHALOM, date: DATE },
      ok(toHaShalom),
      (_from, _to, signal) =>
        new Promise((_, reject) =>
          signal.addEventListener("abort", () => {
            aborted = true
            reject(new Error("aborted"))
          }),
        ),
    )
    expect(Date.now() - startedAt).toBeLessThan(ALTERNATIVE_GRACE_MS + 1_000)
    expect(aborted).toBe(true)
    expect(alternativeOf(reply)).toBeUndefined()
  })

  test("passes a failed asked search through, stopping the alternative one", async () => {
    let aborted = false
    const reply = await withAlternativeTravels(
      { fromStation: HADERA_WEST, toStation: HASHALOM, date: DATE },
      async () => ({ status: 504, body: { error: "Failed to fetch rail data" } }),
      (_from, _to, signal) =>
        new Promise((resolve) =>
          signal.addEventListener("abort", () => {
            aborted = true
            resolve(result(toSavidor))
          }),
        ),
    )
    expect(reply).toEqual({ status: 504, body: { error: "Failed to fetch rail data" } })
    expect(aborted).toBe(true)
  })
})
