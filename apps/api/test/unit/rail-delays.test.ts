import { describe, expect, test } from "bun:test"
import { delayAtOrigin, liveDelayMissingShare, withTrainDelays } from "../../src/requests/rail-delays"
import type { RailApiGetRoutesResult, Train } from "../../src/types/rail-response"

// Lod (5000) → Be'er Sheva North (7300) trains, as the rail API answered on 2026-12-07 at 16:06.
const RUN_37 = [3600, 3700, 4600, 4900, 5000, 5010, 6900, 6150, 7000, 8550, 7300, 7320]
const RUN_39 = [2100, 2200, 2300, 3500, ...RUN_37]
const RUN_259 = [2800, 2820, 3100, 3300, 3310, 3400, 3500, 3600, 3700, 4600, 4900, 4800, 5150, 5000, 5300, 5200, 5410, 5800, 5900]

const train = (run: number[], diffs: [number, number][], overrides: Partial<Train> = {}): Train =>
  ({
    orignStation: 5000,
    trainPosition: null,
    etaDiffTimes: diffs.map(([stationId, difMin]) => ({ stationId, difMin })),
    routeStations: run.map((stationId) => ({ stationId })),
    ...overrides,
  }) as unknown as Train

describe("delayAtOrigin", () => {
  test("takes the boarding station's own entry", () => {
    // #259
    const diffs: [number, number][] = [
      [4900, 5],
      [4800, 4],
      [5150, 4],
      [5000, 4],
      [5300, 3],
    ]
    expect(delayAtOrigin(train(RUN_259, diffs))).toBe(4)
  })

  test("takes the closest station before it while the train is on its way there", () => {
    // #39
    const diffs: [number, number][] = [
      [3500, 5],
      [3600, 4],
      [3700, 1],
      [4600, 2],
      [4900, 2],
      [7000, 2],
    ]
    expect(delayAtOrigin(train(RUN_39, diffs))).toBe(2)
  })

  test("takes the closest station after it once the train has left", () => {
    // #37, +5 in the official app
    expect(
      delayAtOrigin(
        train(RUN_37, [
          [6150, 5],
          [7000, 5],
        ]),
      ),
    ).toBe(5)
  })

  test("keeps a train running early, in whole minutes", () => {
    expect(delayAtOrigin(train(RUN_37, [[5000, -1]]))).toBe(-1)
    expect(delayAtOrigin(train(RUN_37, [[5000, 2.6]]))).toBe(3)
  })

  test("searches the whole run when the boarding station isn't on it", () => {
    expect(delayAtOrigin(train(RUN_37, [[3600, 3]], { orignStation: 9999 }))).toBe(3)
  })

  test("is undefined without entries", () => {
    expect(delayAtOrigin(train(RUN_37, []))).toBeUndefined()
  })
})

describe("withTrainDelays", () => {
  const result = (trainOnIt: Train) => ({ result: { travels: [{ trains: [trainOnIt] }] } }) as unknown as RailApiGetRoutesResult
  const position = (answer: RailApiGetRoutesResult) => withTrainDelays(answer).result.travels[0].trains[0].trainPosition

  test("fills calcDiffMinutes from etaDiffTimes", () => {
    expect(position(result(train(RUN_37, [[6150, 5]])))).toEqual({ calcDiffMinutes: 5 })
  })

  test("keeps a delay the rail API gave itself", () => {
    expect(position(result(train(RUN_37, [[6150, 5]], { trainPosition: { calcDiffMinutes: 2 } })))).toEqual({
      calcDiffMinutes: 2,
    })
  })

  test("leaves a train without entries as it was", () => {
    expect(position(result(train(RUN_37, [])))).toBeNull()
  })
})

describe("liveDelayMissingShare", () => {
  // 16:10 in Israel on 2026-12-07.
  const NOW = Date.parse("2026-12-07T14:10:00Z")
  const leg = (departure: string, arrival: string, calcDiffMinutes?: number, runStart = "15:00") =>
    ({
      trainNumber: Number(departure.replace(":", "")),
      departureTime: `2026-12-07T${departure}:00`,
      arrivalTime: `2026-12-07T${arrival}:00`,
      trainPosition: calcDiffMinutes === undefined ? null : { calcDiffMinutes },
      routeStations: [{ stationId: 3700, arrivalTime: runStart }],
    }) as unknown as Train
  const answer = (...trains: Train[]) =>
    ({ result: { travels: trains.map((train) => ({ trains: [train] })) } }) as unknown as RailApiGetRoutesResult

  test("is the share of trains on the way that have no delay", () => {
    const trains = [leg("15:39", "16:44", 5), leg("15:45", "17:10"), leg("16:05", "17:50", 4), leg("16:19", "17:50")]
    expect(liveDelayMissingShare(answer(...trains), NOW)).toBeCloseTo(1 / 3)
  })

  test("leaves out runs that started under 10 minutes ago", () => {
    const trains = [
      leg("15:39", "16:44", 5),
      leg("15:45", "17:10", 3),
      leg("16:05", "17:50", undefined, "16:02"),
      leg("16:08", "17:50"),
    ]
    expect(liveDelayMissingShare(answer(...trains), NOW)).toBeCloseTo(1 / 3)
  })

  test("reads a run start after the boarding time as the day before", () => {
    const trains = [leg("15:39", "16:44", 5), leg("00:05", "17:10", undefined, "23:50"), leg("15:50", "17:10")]
    expect(liveDelayMissingShare(answer(...trains), NOW)).toBeCloseTo(2 / 3)
  })

  test("is undefined while fewer than two trains are on the way", () => {
    expect(liveDelayMissingShare(answer(leg("15:39", "16:44"), leg("16:19", "17:50", 4)), NOW)).toBeUndefined()
    expect(liveDelayMissingShare(answer(leg("15:39", "16:44"), leg("16:05", "17:50", undefined, "16:05")), NOW)).toBeUndefined()
    expect(liveDelayMissingShare(undefined, NOW)).toBeUndefined()
  })

  test("counts a train shared by several itineraries once", () => {
    expect(liveDelayMissingShare(answer(leg("15:39", "16:44"), leg("15:39", "16:44")), NOW)).toBeUndefined()
  })
})
