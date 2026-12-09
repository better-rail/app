import { describe, expect, it } from "bun:test"
import { displayedStationDelay, stationDelay } from "./station-delay"
import type { Train } from "@/services/api"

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

  it("keeps the delay everywhere without a live position", () => {
    expect(displayedStationDelay(train(), 1)).toBe(4)
  })
})
