/**
 * The station alerts check end to end, with the pushes, the status and the announcements stood in for:
 * the evening-before notice and live station alerts.
 */
import { env } from "cloudflare:test"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"

import type { AnnouncementsState } from "../../src/service-status/state"
import { announcedOnLine } from "../../src/service-status/extraction"
import { sendStationAlert, sendUpcomingNotice } from "../../src/station-alerts/notify"
import type { StationAlertStore, SubscriptionMemory } from "../../src/station-alerts/store"
import { runStationAlertsCheck } from "../../src/station-alerts/watcher"
import { railLineById } from "../../src/status/lines"
import { bindRuntime } from "../../src/runtime"
import { getStationDepartures } from "../../src/status/departures"
import { getServiceStatus } from "../../src/status/service-status"
import type { StationAlertChoice, StoredSubscription } from "../../src/types/station-alerts"

const works: AnnouncementsState["disruptions"][number] = {
  id: "announcement:abc",
  kind: "suspension",
  fromStationId: "3500",
  toStationId: "3700",
  stationIds: [],
  lineIds: [],
  windows: [{ from: "2026-09-13T04:30:00", to: "2026-09-14T04:00:00" }],
  reason: { he: "עבודות", en: "Works", ru: "Работы", ar: "أعمال" },
  alternatives: [],
  sourceIds: ["u1"],
}

vi.mock("../../src/station-alerts/notify", () => ({ sendStationAlert: vi.fn(), sendUpcomingNotice: vi.fn() }))
vi.mock("../../src/status/departures", () => ({ getStationDepartures: vi.fn() }))
vi.mock("../../src/status/service-status", () => ({ getServiceStatus: vi.fn() }))
vi.mock("../../src/service-status/state", () => ({ getAnnouncementsState: async () => ({ disruptions: [works] }) }))

const store = (choice: Partial<StationAlertChoice>) => {
  const subscription: StoredSubscription = {
    token: "a".repeat(64),
    provider: "ios",
    locale: "en",
    stations: [{ stationId: "3700", lineIds: null, ...choice }],
    updatedAt: "",
  }
  const memories = new Map<string, SubscriptionMemory>()
  const subscriptions = [subscription]
  const fake: Partial<StationAlertStore> = {
    readSubscriptions: async () => [...subscriptions],
    readMemories: async () => new Map(memories),
    writeMemory: async (token, memory) => void memories.set(token, memory),
    removeSubscription: async () => void subscriptions.splice(0),
  }
  return fake as StationAlertStore
}

/** Whether the works are on, on the line's status. */
const status = (inForce: boolean) => {
  const line = railLineById.get("2")!
  const disruption = announcedOnLine(line, works, works.windows[0])!
  vi.mocked(getServiceStatus).mockResolvedValue({
    lines: [{ lineId: "2", line, level: inForce ? disruption.level : "goodService", disruptions: inForce ? [disruption] : [] }],
  } as never)
}

// September: Israel is on UTC+3.
const at = (israelTime: string) => vi.setSystemTime(new Date(`${israelTime}+03:00`))

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] })
  vi.mocked(sendUpcomingNotice).mockReset().mockResolvedValue("sent")
  vi.mocked(sendStationAlert).mockReset().mockResolvedValue("sent")
  vi.mocked(getStationDepartures).mockReset().mockResolvedValue(null)
  status(false)
})
afterEach(() => void vi.useRealTimers())

describe("the evening before", () => {
  it("tells of Sunday's works once on Saturday evening, and not again as they begin", async () => {
    const alerts = store({ dayTypes: ["weekday", "night"] })
    at("2026-09-12T20:00:00")
    await runStationAlertsCheck(alerts)
    expect(sendUpcomingNotice).not.toHaveBeenCalled()

    for (const time of ["20:30:00", "20:31:00", "22:00:00"]) {
      at(`2026-09-12T${time}`)
      await runStationAlertsCheck(alerts)
    }
    expect(sendUpcomingNotice).toHaveBeenCalledTimes(1)
    expect(vi.mocked(sendUpcomingNotice).mock.calls[0][3].body).toContain("Planned works on Sunday")
    // It waits for an offline phone until the works begin.
    expect(vi.mocked(sendUpcomingNotice).mock.calls[0][4]).toBe(8 * 60 * 60_000)

    status(true)
    for (const time of ["04:31:00", "04:33:00", "04:35:00"]) {
      at(`2026-09-13T${time}`)
      await runStationAlertsCheck(alerts)
    }
    expect(sendStationAlert).not.toHaveBeenCalled()
  })

  it("says nothing to a weekend traveller", async () => {
    const alerts = store({ dayTypes: ["weekend"] })
    at("2026-09-12T20:30:00")
    await runStationAlertsCheck(alerts)
    expect(sendUpcomingNotice).not.toHaveBeenCalled()
  })

  it("tries again when the push fails, and leaves the start to the live alert when it never got through", async () => {
    vi.mocked(sendUpcomingNotice).mockResolvedValue("failed")
    const alerts = store({ dayTypes: null })
    for (const time of ["20:30:00", "20:31:00"]) {
      at(`2026-09-12T${time}`)
      expect((await runStationAlertsCheck(alerts)).pushed).toBe(0)
    }
    expect(sendUpcomingNotice).toHaveBeenCalledTimes(2)

    status(true)
    for (const time of ["04:31:00", "04:33:00"]) {
      at(`2026-09-13T${time}`)
      await runStationAlertsCheck(alerts)
    }
    expect(sendStationAlert).toHaveBeenCalledTimes(1)
  })

  it("drops a device that is gone", async () => {
    vi.mocked(sendUpcomingNotice).mockResolvedValue("unregistered")
    const alerts = store({ dayTypes: null })
    at("2026-09-12T20:30:00")
    expect((await runStationAlertsCheck(alerts)).dropped).toBe(1)
    expect(await alerts.readSubscriptions()).toEqual([])
  })
})

it("retries a failed cancellation and keeps push tokens out of history", async () => {
  bindRuntime(env as never)
  const train = { trainNumber: 230, time: "2026-09-13T16:48:00", delayMinutes: 0, destinationStationId: "5900", cancelled: true }
  vi.mocked(getStationDepartures).mockResolvedValue({
    realtime: { available: true },
    lines: [{ lineId: "2", directions: [{ towardsStationId: "5900", trains: [train] }] }],
  } as never)
  vi.mocked(sendStationAlert).mockResolvedValueOnce("failed")
  const alerts = store({ lineIds: ["2"] })
  for (const time of ["16:20:00", "16:21:00", "16:22:00", "16:23:00"]) {
    at(`2026-09-13T${time}`)
    await runStationAlertsCheck(alerts)
  }
  expect(sendStationAlert).toHaveBeenCalledTimes(2)
  const body = "The 16:48 to Ashkelon is cancelled"
  expect(vi.mocked(sendStationAlert).mock.calls[1][3]).toEqual({ title: "Tel Aviv - Savidor Center", body })

  const { results } = await env.DB.prepare("SELECT * FROM alert_history ORDER BY id").all()
  expect(results).toMatchObject([
    { devices: 0, failed: 1 },
    { devices: 1, failed: 0, body },
  ])
  expect(JSON.stringify(results)).not.toContain("a".repeat(64))
})

describe("a late train calling at two followed stations", () => {
  const follow = async (times: string[]) => {
    bindRuntime(env as never)
    vi.mocked(getStationDepartures).mockImplementation(async (stationId) => {
      const time = stationId === "3700" ? "2026-09-13T16:48:00" : "2026-09-13T17:10:00"
      const train = { trainNumber: 230, time, delayMinutes: 16, destinationStationId: "5900", cancelled: false }
      return {
        realtime: { available: true },
        lines: [{ lineId: "2", directions: [{ towardsStationId: "5900", trains: [train] }] }],
      } as never
    })
    const alerts = store({})
    const [subscription] = await alerts.readSubscriptions()
    subscription.stations.unshift({ stationId: "5000", lineIds: null } as StationAlertChoice)
    for (const time of times) {
      at(`2026-09-13T${time}`)
      await runStationAlertsCheck(alerts)
    }
    return vi.mocked(sendStationAlert).mock.calls.map((call) => call[2])
  }

  it("is told of once", async () => {
    expect(await follow(["16:20:00", "16:21:00", "16:22:00", "17:06:00", "17:07:00"])).toEqual(["3700"])
  })

  it("is tried again after a failed push, and then not repeated", async () => {
    vi.mocked(sendStationAlert).mockResolvedValueOnce("failed")
    expect(await follow(["16:20:00", "16:21:00", "16:22:00", "16:23:00", "16:24:00"])).toEqual(["3700", "3700"])
  })
})
