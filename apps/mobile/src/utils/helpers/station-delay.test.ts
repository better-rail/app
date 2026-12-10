import { describe, expect, it } from "bun:test"
import { displayedStationDelay, rideStateDelay, stationDelay } from "./station-delay"
import type { RouteItem, Train } from "@/services/api"
import { getArrivalAlarmFireDate } from "./arrival-alarm-helpers"
import { findClosestStationInRoute, getRideStatus, getTrainFromStationId } from "./ride-helpers"

// Runs 1 -> 2 -> 3 -> 4, 4 minutes late, with forecasts for stations 3 and 4 only.
const train = (position: { currentLastStation?: number; nextStation?: number } = {}, etaDiffTimes = FORECASTS) =>
  ({
    delay: 4,
    routeStations: [1, 2, 3, 4].map((stationId) => ({ stationId, arrivalTime: "", crowded: 0, platform: 0 })),
    trainPosition: { calcDiffMinutes: 4, ...position },
    etaDiffTimes,
  }) as unknown as Train

const FORECASTS = [
  { stationId: 3, difMin: 2 },
  { stationId: 4, difMin: 0 },
]

describe("stationDelay", () => {
  it("uses the station's own forecast", () => {
    expect(stationDelay(train(), 3)).toBe(2)
    expect(stationDelay(train(), 4)).toBe(0)
  })

  it("falls back to the train's delay without a forecast", () => {
    expect(stationDelay(train(), 2)).toBe(4)
  })

  it("never forecasts an early train", () => {
    expect(stationDelay(train({}, [{ stationId: 3, difMin: -2 }]), 3)).toBe(0)
  })
})

describe("displayedStationDelay", () => {
  it("shows no delay at stations the train already left", () => {
    expect(displayedStationDelay(train({ currentLastStation: 3, nextStation: 4 }), 2)).toBe(0)
    expect(displayedStationDelay(train({ currentLastStation: 3, nextStation: 4 }), 3)).toBe(0)
  })

  it("keeps the delay at the station the train stands at", () => {
    expect(displayedStationDelay(train({ currentLastStation: 3, nextStation: 0 }), 3)).toBe(2)
  })
})

describe("rideStateDelay", () => {
  const T0 = new Date("2026-12-09T10:00:00").getTime()
  const min = 60_000
  // Change at station 4: 1 -> 4 (stopping at 2) arrives 10:20, 4 -> 7 leaves 10:25
  const leg = (
    originStationId: number,
    destinationStationId: number,
    departure: number,
    arrival: number,
    difMin: [number, number],
  ) =>
    ({
      trainNumber: originStationId,
      originStationId,
      destinationStationId,
      departureTime: departure,
      arrivalTime: arrival,
      delay: 0,
      stopStations: originStationId === 1 ? [{ stationId: 2, departureTime: T0 + 10 * min }] : [],
      etaDiffTimes: [
        { stationId: originStationId, difMin: difMin[0] },
        { stationId: destinationStationId, difMin: difMin[1] },
      ],
    }) as unknown as Train
  const route = {
    trains: [leg(1, 4, T0, T0 + 20 * min, [6, 1]), leg(4, 7, T0 + 25 * min, T0 + 40 * min, [10, 0])],
  } as unknown as RouteItem

  it("counts waiting by the boarding forecast and riding by the arrival forecast", () => {
    expect(rideStateDelay(route, 1, T0)).toBe(6)
    expect(rideStateDelay(route, 2, T0)).toBe(1)
  })

  it("counts the way to a change station by the incoming train's arrival forecast", () => {
    expect(rideStateDelay(route, 4, T0 + 15 * min)).toBe(1)
    expect(rideStateDelay(route, 4, T0 + 22 * min)).toBe(10)
  })
  it("waits at a change station until the next train's forecast departure", () => {
    // Arrived 10:21, the next train leaves 10:35
    const at = T0 + 22 * min
    const nextStationId = findClosestStationInRoute(route, at)
    expect(nextStationId).toBe(4)
    const delay = rideStateDelay(route, nextStationId, at)
    expect(getRideStatus(route, getTrainFromStationId(route, 4), 4, delay, at)).toBe("inExchange")
  })
})

describe("getArrivalAlarmFireDate", () => {
  it("never rings before the forecast departure", () => {
    // 10:00-10:08, leaving 4 late and arriving on time: a 10 minute lead rings as it leaves, at 10:04
    const route = {
      trains: [
        {
          originStationId: 1,
          destinationStationId: 4,
          departureTime: 0,
          arrivalTime: 8 * 60_000,
          delay: 0,
          etaDiffTimes: [
            { stationId: 1, difMin: 4 },
            { stationId: 4, difMin: 0 },
          ],
        },
      ],
    } as unknown as RouteItem
    expect(getArrivalAlarmFireDate(route, 0, 10)).toBe(4 * 60_000)
  })
})
