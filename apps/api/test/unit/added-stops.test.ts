import { describe, expect, test } from "bun:test"

import {
  type AddedStop,
  type Call,
  type Run,
  addedCalls,
  addedStopTexts,
  withAddedStops,
} from "../../src/service-status/added-stops"
import { type AnnouncedUpdate, updatesAt } from "../../src/service-status/updates"

const HASHALOM = "4600"
/** The show at the Menora arena: Sundays to Thursdays, the last evening's trains leaving after midnight. */
const WINDOWS = [{ from: "2026-11-29T00:00:00", to: "2027-01-01T04:00:00" }]

const DURING = ["2026-12-29", "2026-12-30", "2026-12-31"]
const AFTER = ["2027-01-03", "2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07"]

const runs = (trainNumber: number, dates: string[]): Run[] => dates.map((date) => ({ trainNumber, date }))
const calls = (trainNumber: number, clock: number, dates: string[]): Call[] =>
  runs(trainNumber, dates).map((run) => ({ ...run, tripId: `${trainNumber}-${run.date}`, offsetSec: clock * 60 }))

const LATE = 24 * 60 + 24
const NIGHT = 51

describe("addedCalls", () => {
  const added = (c: Call[], r: Run[]) => addedCalls(c, r, WINDOWS).map((call) => call.trainNumber)

  test("the trains that stop there only while it lasts, in the order of the night", () => {
    const always = calls(20, 600, [...DURING, ...AFTER])
    expect(
      added(
        [...calls(701, NIGHT, ["2026-12-29", "2026-12-31"]), ...always, ...calls(198, LATE, DURING)],
        [
          ...runs(198, [...DURING, ...AFTER]),
          ...runs(701, ["2026-12-29", "2026-12-31", ...AFTER]),
          ...runs(20, [...DURING, ...AFTER]),
        ],
      ),
    ).toEqual([198, 701])
  })

  test("a train that runs only while it lasts has no added stop, and one that skips an evening is another matter", () => {
    expect(added(calls(2, LATE, DURING), runs(2, DURING))).toEqual([])
    expect(added(calls(198, LATE, DURING.slice(1)), runs(198, [...DURING, ...AFTER]))).toEqual([])
  })

  test("only like weekdays tell", () => {
    // Passes on a Sunday, but on Sundays it may always do so
    expect(added(calls(198, LATE, DURING), runs(198, [...DURING, "2027-01-03"]))).toEqual([])
  })

  test("as many as a whole timetable are not a few stops", () => {
    const numbers = Array.from({ length: 9 }, (_, i) => 100 + i)
    const all = [...DURING, ...AFTER]
    expect(
      added(
        numbers.flatMap((n) => calls(n, LATE, DURING)),
        numbers.flatMap((n) => runs(n, all)),
      ),
    ).toEqual([])
  })
})

const train: AddedStop = { trainNumber: 198, stationId: HASHALOM, time: "00:24", fromStationId: "400", toStationId: "1600" }

const update = (overrides: Partial<AnnouncedUpdate> = {}): AnnouncedUpdate => {
  const text = (en: string) => ({ he: en, en, ru: en, ar: en })
  return {
    id: "update:1",
    category: "service",
    isFault: false,
    title: text("More stops at Tel Aviv HaShalom"),
    summary: text("Several trains also stop at Tel Aviv HaShalom."),
    details: [text("Sundays to Thursdays")],
    lineIds: [],
    closedStationIds: [],
    stationIds: [HASHALOM],
    addedStopStationIds: [HASHALOM],
    windows: WINDOWS,
    sourceIds: ["u1"],
    ...overrides,
  }
}

describe("withAddedStops", () => {
  const feed = (feedId: string) => async () => ({ feedId, feedStartDate: null, feedEndDate: null })
  const finds = (trains: AddedStop[]) => async () => trains

  test("what one feed told stays when the next cannot tell", async () => {
    const [found] = await withAddedStops([update()], [], feed("47"), finds([train]))
    expect(found.addedStops).toEqual({ feedId: "47", stationIds: [HASHALOM], trains: [train] })
    const [later] = await withAddedStops([update()], [found], feed("48"), finds([]))
    expect(later.addedStops).toEqual({ feedId: "48", stationIds: [HASHALOM], trains: [train] })
  })

  test("looks once in a feed, and goes without when it cannot look", async () => {
    let looks = 0
    const look = async () => {
      looks++
      return [train]
    }
    const [found] = await withAddedStops([update()], [], feed("47"), look)
    await withAddedStops([update()], [found], feed("47"), look)
    expect(looks).toBe(1)

    const failing = async () => {
      throw new Error("D1 is overloaded")
    }
    expect((await withAddedStops([update()], [found], feed("48"), failing))[0].addedStops?.trains).toEqual([train])
    expect((await withAddedStops([update()], [], failing, look))[0].addedStops).toBeUndefined()
  })

  test("the apps get each train as a point of the details", () => {
    const addedStops = { feedId: "47", stationIds: [HASHALOM], trains: [train] }
    const [shown] = updatesAt([update({ addedStops })], [], Date.parse("2026-12-30T09:00:00Z"))
    expect(shown.details.map((d) => d.he)).toEqual([
      "רכבת 198 ממודיעין מרכז לנהריה: עצירה בתל אביב השלום בשעה 00:24.",
      "Sundays to Thursdays",
    ])
    expect(addedStopTexts([train])[0].en).toBe("Train 198 from Modi'in Center to Nahariya: stops at Tel Aviv HaShalom at 00:24.")
  })

  test("a train that is another on some days is one point", () => {
    const late = { ...train, trainNumber: 701, time: "00:51", fromStationId: "3500", toStationId: "680" }
    const short = { ...late, trainNumber: 9701, toStationId: "8600" }
    expect(addedStopTexts([train, short, late]).map((t) => t.en)).toEqual([
      "Train 198 from Modi'in Center to Nahariya: stops at Tel Aviv HaShalom at 00:24.",
      "Train 701 from Herzliya to Jerusalem Yitzhak Navon (on some days 9701 to Ben Gurion Airport): stops at Tel Aviv HaShalom at 00:51.",
    ])
  })
})
