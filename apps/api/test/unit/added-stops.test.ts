import { describe, expect, test } from "bun:test"

import {
  type AddedStop,
  type Call,
  type Run,
  addedStopTexts,
  addedStopsAt,
  withAddedStops,
} from "../../src/service-status/added-stops"
import { type AnnouncedUpdate, updatesAt } from "../../src/service-status/updates"

const HASHALOM = "4600"
/** The show at the Menora arena: Sundays to Thursdays, the last evening's trains leaving after midnight. */
const SHOW = { from: "2026-11-29T00:00:00", to: "2027-01-01T04:00:00" }

const DURING = ["2026-12-29", "2026-12-30", "2026-12-31"]
const AFTER = ["2027-01-03", "2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07"]

/** Modi'in Center, HaHagana, Savidor Center, Nahariya: past HaShalom. */
const PAST = ["400", "4900", "3700", "1600"]
const CALLING = ["400", "4900", HASHALOM, "3700", "1600"]

type Trips = { calls: Call[]; runs: Run[]; stops: [string, string[]][] }

/** A train on these dates with these stops, leaving HaShalom, where it has it, at `clock` minutes. */
const trips = (trainNumber: number, dates: string[], stops: string[], clock = 0): Trips => {
  const tripId = `${trainNumber}-${stops.join("-")}-${clock}`
  const runs = dates.map((date) => ({ trainNumber, date, tripId }))
  const calls = stops.includes(HASHALOM) ? runs.map((run) => ({ ...run, offsetSec: clock * 60 })) : []
  return { runs, calls, stops: [[tripId, stops]] }
}

const LATE = 24 * 60 + 24
const NIGHT = 51

const at = (all: Trips[], windows = [SHOW], known: AddedStop[] = []) =>
  addedStopsAt(
    {
      stationId: HASHALOM,
      calls: all.flatMap((t) => t.calls),
      runs: all.flatMap((t) => t.runs),
      stops: new Map(all.flatMap((t) => t.stops)),
    },
    windows,
    known,
  )
const numbers = (stops: AddedStop[]) => stops.map((stop) => stop.trainNumber)

const train: AddedStop = {
  trainNumber: 198,
  stationId: HASHALOM,
  offsetSec: LATE * 60,
  fromStationId: "400",
  toStationId: "1600",
  window: SHOW,
}

describe("addedStopsAt", () => {
  test("the trains that stop there only while it lasts, in the order of the night", () => {
    const found = at([
      trips(701, ["2026-12-29", "2026-12-31"], CALLING, NIGHT),
      trips(701, AFTER, PAST),
      trips(20, [...DURING, ...AFTER], CALLING, 600),
      trips(198, DURING, CALLING, LATE),
      trips(198, AFTER, PAST),
    ])
    expect(numbers(found)).toEqual([198, 701])
    expect(found[0]).toEqual(train)
  })

  test("a train that runs only while it lasts has no added stop, and one that skips an evening is another matter", () => {
    expect(at([trips(2, DURING, CALLING, LATE)])).toEqual([])
    expect(at([trips(198, DURING.slice(1), CALLING, LATE), trips(198, ["2026-12-29", ...AFTER], PAST)])).toEqual([])
  })

  test("only like weekdays tell", () => {
    // Passes on a Sunday, but on Sundays it may always do so
    expect(at([trips(198, DURING, CALLING, LATE), trips(198, ["2027-01-03"], PAST)])).toEqual([])
  })

  test("a train that does not get that far on the other days does not run past", () => {
    expect(at([trips(198, DURING, CALLING, LATE), trips(198, AFTER, ["400", "4900"])])).toEqual([])
    // One of the days is enough
    const holiday = trips(198, ["2027-01-05"], ["400", "4900"])
    expect(numbers(at([trips(198, DURING, CALLING, LATE), holiday, trips(198, ["2027-01-06"], PAST)]))).toEqual([198])
  })

  test("a train that is at another hour or for another place on some of the days is left out", () => {
    const [first, ...others] = DURING
    const after = trips(198, AFTER, PAST)
    expect(at([trips(198, [first], CALLING, LATE), trips(198, others, CALLING, LATE + 17), after])).toEqual([])
    expect(at([trips(198, [first], CALLING, LATE), trips(198, others, [...CALLING, "1500"], LATE), after])).toEqual([])
  })

  test("as many as a whole timetable are not a few stops", () => {
    const many = Array.from({ length: 9 }, (_, i) => 100 + i)
    expect(at(many.flatMap((n) => [trips(n, DURING, CALLING, LATE), trips(n, AFTER, PAST)]))).toEqual([])
  })

  test("each period has its own trains", () => {
    const first = { from: "2026-12-29T00:00:00", to: "2026-12-30T04:00:00" }
    const second = { from: "2027-01-05T00:00:00", to: "2027-01-06T04:00:00" }
    const found = at(
      [
        trips(198, ["2026-12-29"], CALLING, 1200),
        trips(198, ["2027-01-05", "2027-01-12"], PAST),
        trips(20, ["2027-01-05"], CALLING, 1200),
        trips(20, ["2026-12-29", "2027-01-12"], PAST),
      ],
      [first, second],
    )
    // Neither calls there in the other period: only the days outside both tell of them
    expect(found.map((stop) => [stop.trainNumber, stop.window])).toEqual([
      [198, first],
      [20, second],
    ])
  })

  test("what is known stays until the timetable disproves it", () => {
    const known = (all: Trips[]) => numbers(at(all, [SHOW], [train]))
    // Nothing to tell by: only days of the change, or none of them
    expect(known([trips(198, DURING, CALLING, LATE)])).toEqual([198])
    expect(known([trips(198, AFTER, PAST)])).toEqual([198])
    // It stops there after the change too, or no more during it, or at another hour
    expect(known([trips(198, [...DURING, ...AFTER], CALLING, LATE)])).toEqual([])
    expect(known([trips(198, [...DURING, ...AFTER], PAST)])).toEqual([])
    expect(known([trips(198, DURING, CALLING, LATE + 17)])).toEqual([])
    // Or at an hour out of the change, on all of its days or on some
    const evening = { from: "2026-12-29T18:00:00", to: "2026-12-29T20:00:00" }
    const early = { ...train, offsetSec: 19 * 3600, window: evening }
    const day = ["2026-12-29"]
    expect(at([trips(198, day, CALLING, 19 * 60)], [evening], [early])).toEqual([early])
    expect(at([trips(198, day, CALLING, 21 * 60)], [evening], [early])).toEqual([])
    expect(at([trips(198, day, CALLING, 21 * 60), trips(198, ["2027-01-05"], PAST)], [evening], [early])).toEqual([])
    // What went for another period does not go for this one
    expect(at([], [{ ...SHOW, to: "2027-02-01T04:00:00" }], [train])).toEqual([])
  })
})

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
    windows: [SHOW],
    sourceIds: ["u1"],
    ...overrides,
  }
}

describe("withAddedStops", () => {
  const feed = (feedId: string) => async () => ({ feedId, feedStartDate: null, feedEndDate: null })

  test("a new feed is looked in with what is known of the same stations and period", async () => {
    const asked: AddedStop[][] = []
    const look = async (_feedId: string, _stationId: string, _windows: unknown, known: AddedStop[]) => {
      asked.push(known)
      return [train]
    }
    const [found] = await withAddedStops([update()], [], feed("47"), look)
    expect(found.addedStops).toMatchObject({ feedId: "47", trains: [train] })
    await withAddedStops([update()], [found], feed("48"), look)
    // Another period: looked for anew, in the same feed too
    await withAddedStops([update({ windows: [{ ...SHOW, to: "2027-02-01T04:00:00" }] })], [found], feed("47"), look)
    expect(asked).toEqual([[], [train], []])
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
    const later = { ...train, trainNumber: 20, window: { from: "2027-01-10T00:00:00", to: "2027-01-11T04:00:00" } }
    const addedStops = { feedId: "47", scope: "", trains: [train, later] }
    const [shown] = updatesAt([update({ addedStops })], [], Date.parse("2026-12-30T09:00:00Z"))
    expect(shown.details.map((d) => d.he)).toEqual([
      "רכבת 198 ממודיעין מרכז לנהריה עוצרת בתל אביב השלום בשעה 00:24.",
      "Sundays to Thursdays",
    ])
    expect(addedStopTexts([train])[0].en).toBe("Train 198 from Modi'in Center to Nahariya stops at Tel Aviv HaShalom at 00:24.")
  })

  test("a train that is another on some days is one point", () => {
    const late = { ...train, trainNumber: 701, offsetSec: NIGHT * 60, fromStationId: "3500", toStationId: "680" }
    const short = { ...late, trainNumber: 9701, toStationId: "8600" }
    expect(addedStopTexts([train, short, late]).map((t) => t.en)).toEqual([
      "Train 198 from Modi'in Center to Nahariya stops at Tel Aviv HaShalom at 00:24.",
      "Train 701 from Herzliya to Jerusalem Yitzhak Navon (on some days 9701 to Ben Gurion Airport) stops at Tel Aviv HaShalom at 00:51.",
    ])
  })
})
