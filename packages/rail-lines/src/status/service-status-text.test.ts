import { describe, expect, test } from "bun:test"
import type { AffectedTrain, Disruption, LineStatus } from "./api"
import {
  alternativeLabelKeys,
  clockTime,
  disruptionReason,
  disruptionSummary,
  disruptionUntil,
  lineLevels,
  lineName,
  localizedText,
  openStateDetail,
  trainConsequence,
} from "./service-status-text"

const disruption = (overrides: Partial<Disruption>): Disruption => ({
  id: "d",
  kind: "delays",
  level: "minorDelays",
  section: null,
  trains: [],
  ...overrides,
})

const train = (overrides: Partial<AffectedTrain>): AffectedTrain => ({
  trainNumber: 101,
  status: "delayed",
  originStationId: "1600",
  destinationStationId: "400",
  departureTime: "2026-09-10T08:30:00",
  arrivalTime: "2026-09-10T10:30:00",
  delayMinutes: 7,
  ...overrides,
})

const echo: LineStatus["line"] = { badge: "99", color: "#000000", name: { he: "קו", en: "Line" }, stationIds: [] }

describe("service status text", () => {
  test("a line's name comes from the catalogue, else from the server's echo", () => {
    expect(lineName({ lineId: "1", line: echo }, "ru")).toBe("Нагария – Модиин")
    expect(lineName({ lineId: "99", line: echo }, "he")).toBe("קו")
    expect(lineName({ lineId: "99", line: echo }, "ar")).toBe("Line")
  })

  test("a line's levels are its disruptions' worst first, each once, extra trains left out", () => {
    const levels = lineLevels({
      level: "partSuspended",
      disruptions: [
        disruption({ level: "partSuspended" }),
        disruption({ level: "minorDelays" }),
        disruption({ level: "minorDelays" }),
        disruption({ kind: "extraTrains", level: "goodService" }),
      ],
    })
    expect(levels).toEqual(["partSuspended", "minorDelays"])
    expect(
      lineLevels({ level: "goodService", disruptions: [disruption({ kind: "extraTrains", level: "goodService" })] }),
    ).toEqual(["goodService"])
  })

  test("a disruption's summary names its stretch, or the stations skipped", () => {
    const section = { fromStationId: "5000", toStationId: "6300", stationIds: ["5000", "5010", "6300"] }
    expect(disruptionSummary(disruption({}))).toBeUndefined()
    expect(disruptionSummary(disruption({ kind: "suspension", section }))).toEqual({
      key: "serviceStatus.noServiceBetween",
      params: { from: "5000", to: "6300" },
    })
    expect(disruptionSummary(disruption({ kind: "delays", section }))?.key).toBe("serviceStatus.affectedStretch")
    expect(
      disruptionSummary(
        disruption({ kind: "skippedStops", section: { fromStationId: "8600", toStationId: "8600", stationIds: ["8600"] } }),
      ),
    ).toEqual({ key: "serviceStatus.notStoppingAt", params: { stations: ["8600"] } })
  })

  test("a train's consequence", () => {
    expect(trainConsequence(train({}))).toEqual({ key: "serviceStatus.minutesLate", params: { minutes: 7 } })
    expect(trainConsequence(train({ status: "cancelled" })).key).toBe("serviceStatus.cancelled")
    expect(trainConsequence(train({ status: "curtailed", actualDestinationStationId: "2100" })).params).toEqual({
      station: "2100",
    })
    expect(trainConsequence(train({ status: "curtailed" })).params).toEqual({ station: "400" })
    expect(trainConsequence(train({ status: "skippingStops", skippedStationIds: ["8600"] })).params).toEqual({
      stations: ["8600"],
    })
    expect(trainConsequence(train({ status: "added" }))).toEqual({ key: "serviceStatus.addedTrain", params: { time: "08:30" } })
    expect(clockTime("2026-09-10T23:05:00")).toBe("23:05")
  })

  test("localized text falls back to English, then any language", () => {
    expect(localizedText({ he: "א", en: "a", ru: "", ar: "" }, "ru")).toBe("a")
    expect(localizedText({ he: "א", en: "", ru: "", ar: "" }, "ar")).toBe("א")
    expect(disruptionReason(disruption({ reason: { he: "א", en: "a", ru: "б", ar: "ب" } }), "ar")).toBe("ب")
    expect(disruptionReason(disruption({}), "he")).toBeUndefined()
  })

  test("alternatives and until when", () => {
    expect(alternativeLabelKeys({ mode: "shuttle", free: true, description: { he: "", en: "", ru: "", ar: "" } })).toEqual([
      "serviceStatus.modes.shuttle",
      "serviceStatus.free",
    ])
    expect(alternativeLabelKeys({ mode: "bus", free: false, description: { he: "", en: "", ru: "", ar: "" } })).toEqual([
      "serviceStatus.modes.bus",
    ])
    expect(disruptionUntil(disruption({ validity: { from: "2026-08-20T00:00:00", to: "2026-08-23T04:00:00" } }))).toEqual({
      key: "serviceStatus.until",
      params: { time: "2026-08-23T04:00:00" },
    })
    expect(disruptionUntil(disruption({ validity: { from: "2026-08-20T00:00:00", to: null } }))).toBeUndefined()
    expect(disruptionUntil(disruption({ validity: { from: "2026-08-20T00:00:00", to: "soon" } }))).toBeUndefined()
  })

  test("when a station's open state changes next", () => {
    expect(openStateDetail({ state: "open", until: "22:30" }, 1)).toEqual({
      key: "serviceStatus.station.until",
      params: { time: "22:30" },
    })
    expect(openStateDetail({ state: "open", until: null }, 1)).toBeNull()
    expect(openStateDetail({ state: "closed", opensAt: { day: 1, time: "05:00" } }, 1)).toEqual({
      key: "serviceStatus.station.opensAt",
      params: { time: "05:00" },
    })
    expect(openStateDetail({ state: "closed", opensAt: { day: 1, time: "05:00" } }, 7)).toEqual({
      key: "serviceStatus.station.opensOn",
      params: { day: 1, time: "05:00" },
    })
    expect(openStateDetail({ state: "closed", opensAt: null }, 1)).toBeNull()
    expect(openStateDetail({ state: "unknown" }, 1)).toBeNull()
  })
})
