/**
 * The station alerts check end to end, with the pushes, the status and the announcements stood in for.
 */
import { env } from "cloudflare:test"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"

import type { AnnouncedDisruption } from "../../src/service-status/extraction"
import { type AnnouncementsState, getAnnouncementsState } from "../../src/service-status/state"
import type { AnnouncedUpdate } from "../../src/service-status/updates"
import { updatesAt } from "../../src/service-status/updates"
import { sendStationAlert } from "../../src/station-alerts/notify"
import type { StationAlertStore, SubscriptionMemory } from "../../src/station-alerts/store"
import { runStationAlertsCheck } from "../../src/station-alerts/watcher"
import { RAIL_LINES } from "../../src/status/lines"
import { bindRuntime } from "../../src/runtime"
import { getServiceStatus } from "../../src/status/service-status"
import type { StationAlertChoice, StoredSubscription } from "../../src/types/station-alerts"

const windows = [{ from: "2026-09-13T04:30:00", to: "2026-09-14T04:00:00" }]
const works: AnnouncedDisruption = {
  id: "announcement:abc",
  kind: "suspension",
  fromStationId: "3500",
  toStationId: "3700",
  stationIds: [],
  lineIds: [],
  windows,
  reason: { he: "עבודות", en: "Works", ru: "Работы", ar: "أعمال" },
  alternatives: [],
  sourceIds: ["u1"],
}
const text = (en: string) => ({ he: en, en, ru: en, ar: en })
const update = (extra: Partial<AnnouncedUpdate> = {}): AnnouncedUpdate => ({
  id: "update:1",
  category: "disruption",
  isFault: false,
  title: text("Changes in Tel Aviv"),
  summary: text("No trains."),
  details: [],
  lineIds: ["2"],
  closedStationIds: [],
  windows,
  sourceIds: ["u1"],
  ...extra,
})

vi.mock("../../src/station-alerts/notify", () => ({ sendStationAlert: vi.fn() }))
vi.mock("../../src/status/service-status", async (original) => ({ ...(await original<object>()), getServiceStatus: vi.fn() }))
vi.mock("../../src/service-status/state", async (original) => ({ ...(await original<object>()), getAnnouncementsState: vi.fn() }))

// Line 2 leaves every half hour, and the others hardly run.
vi.mock("../../src/db", async (original) => ({ ...(await original<object>()), getActiveFeed: async () => ({ feedId: "f" }) }))
vi.mock("../../src/requests/gtfs-route-api", async (original) => ({
  ...(await original<object>()),
  loadTripsAround: async (_feedId: string, nowNaiveMs: number) =>
    new Map(
      [-30, 0, 30].map((minutes) => {
        const ts = nowNaiveMs + minutes * 60_000
        return [minutes, { trainNumber: 230, stops: [2800, 5900].map((railId) => ({ railId, arrTs: ts, depTs: ts })) }]
      }),
    ),
}))

const store = (stations: Partial<StationAlertChoice>[], memory?: unknown) => {
  const subscription: StoredSubscription = {
    token: "a".repeat(64),
    provider: "ios",
    locale: "en",
    stations: stations.map((choice) => ({ stationId: "3700", lineIds: null, ...choice })),
    updatedAt: "",
  }
  const memories = new Map<string, SubscriptionMemory>()
  if (memory) memories.set(subscription.token, memory as SubscriptionMemory)
  const subscriptions = [subscription]
  const fake: Partial<StationAlertStore> = {
    readSubscriptions: async () => [...subscriptions],
    readMemories: async () => new Map(memories),
    writeMemory: vi.fn(async (token, next) => void memories.set(token, next)),
    removeSubscription: async () => void subscriptions.splice(0),
  }
  return fake as StationAlertStore
}

/** What the world looks like at the next checks. September: Israel is on UTC+3. */
let updates: AnnouncedUpdate[]
let disruptions: AnnouncedDisruption[]
let delaysByLine: Record<string, number[]>

const check = async (alerts: StationAlertStore, ...israelTimes: string[]) => {
  for (const time of israelTimes) {
    vi.setSystemTime(new Date(`${time}+03:00`))
    const lines = RAIL_LINES.map((line) => ({
      lineId: line.id,
      line,
      level: "goodService",
      trains: { active: 8 },
      disruptions: [
        {
          kind: "delays",
          source: "realtime",
          trains: (delaysByLine[line.id] ?? []).map((delayMinutes, i) => ({ trainNumber: i, departureTime: "", delayMinutes })),
        },
      ],
    }))
    const shown = updatesAt(updates, disruptions, Date.parse(`${time}Z`))
    vi.mocked(getServiceStatus).mockResolvedValue({ lines, updates: shown } as never)
    vi.mocked(getAnnouncementsState).mockResolvedValue({ updates, disruptions, items: [] } as unknown as AnnouncementsState)
    await runStationAlertsCheck(alerts)
  }
}
/** The stage, station and body of every push sent so far. */
const pushes = () =>
  vi.mocked(sendStationAlert).mock.calls.map(([, , stationId, message, stage]) => [stage, stationId, message.body])

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] })
  bindRuntime(env as never)
  vi.mocked(sendStationAlert).mockReset().mockResolvedValue("sent")
  updates = []
  disruptions = []
  delaysByLine = {}
})
afterEach(() => void vi.useRealTimers())

describe("severe delays", () => {
  const day = "2026-09-10T"
  const bad = [59, 30, 25]

  it("are told of once for all the followed stations, with every line that has them", async () => {
    const alerts = store([{ stationId: "3100" }, { stationId: "3600" }])
    delaysByLine = { "2": bad, "7": bad, "11": bad }
    await check(alerts, `${day}09:00:00`, `${day}09:01:00`, `${day}09:02:00`, `${day}09:30:00`)
    delaysByLine = { "2": bad, "7": [60], "3": bad }
    await check(alerts, `${day}09:31:00`, `${day}09:32:00`, `${day}09:33:00`)
    const late = (line: string) => `${line}: trains up to 59 minutes late`
    expect(pushes()).toEqual([
      ["severe", "3100", `${late("Binyamina – Ashkelon")}\n${late("Hadera West – Jerusalem")}`],
      ["severe", "3100", `${late("Nahariya – Be'er Sheva")}\n${late("Binyamina – Ashkelon")}`],
    ])
  })

  it("are left out on other lines, other days, and with a train or two", async () => {
    const alerts = store([{ lineIds: ["2"], dayTypes: ["weekday"] }])
    delaysByLine = { "1": bad, "2": [90, 90] }
    await check(alerts, `${day}09:00:00`, `${day}09:01:00`)
    delaysByLine = { "2": bad }
    await check(alerts, "2026-09-11T09:00:00", "2026-09-11T09:01:00")
    expect(pushes()).toEqual([])
  })

  it("take two trains where there is one an hour", async () => {
    delaysByLine = { "1": [90], "2": [90, 90], "7": [30, 30] }
    await check(store([{}]), `${day}09:00:00`, `${day}09:01:00`)
    expect(pushes()).toEqual([["severe", "3700", "Hadera West – Jerusalem: trains up to 30 minutes late"]])
  })

  it("are tried again when the push fails, and recorded without the token", async () => {
    vi.mocked(sendStationAlert).mockResolvedValueOnce("failed")
    delaysByLine = { "2": bad }
    await check(store([{}]), `${day}09:00:00`, `${day}09:01:00`, `${day}09:02:00`, `${day}09:03:00`)
    expect(pushes()).toHaveLength(2)
    const { results } = await env.DB.prepare("SELECT * FROM alert_history ORDER BY id DESC LIMIT 2").all()
    expect(results).toMatchObject([
      { push: "severe", subject: "2", devices: 1, failed: 0 },
      { push: "severe", subject: "2", devices: 0, failed: 1 },
    ])
    expect(JSON.stringify(results)).not.toContain("a".repeat(64))
  })
})

describe("announcements", () => {
  it("are told of once when published, but not what was up before the device's first check", async () => {
    // As stored until 2027, by station
    const alerts = store([{ stationId: "3600" }, {}], { "3700": { trainsAt: 1 } })
    updates = [update({ id: "update:0", sourceIds: ["u0"] })]
    await check(alerts, "2026-09-08T09:00:00", "2026-09-08T09:01:00")
    expect(pushes()).toEqual([])

    updates = [...updates, update(), update({ id: "update:2", sourceIds: ["u2"], lineIds: ["6"] })]
    await check(alerts, "2026-09-08T23:00:00", "2026-09-09T08:00:00", "2026-09-09T08:01:00")
    // Read again, with another wording
    updates = [update({ id: "update:3", category: "service", title: text("Changes") })]
    await check(alerts, "2026-09-09T09:00:00")
    expect(pushes()).toEqual([
      ["update:1", "3600", "Sunday, September 13: No trains."],
      ["update:2", "3600", "Sunday, September 13: No trains."],
    ])
  })

  it("are told of again for a date they gain, with that date", async () => {
    const alerts = store([{}])
    updates = [update()]
    await check(alerts, "2026-09-08T09:00:00")
    updates = [update({ windows: [...windows, { from: "2026-09-20T04:30:00", to: "2026-09-21T04:00:00" }] })]
    await check(alerts, "2026-09-08T09:01:00", "2026-09-08T09:02:00")
    expect(pushes()).toEqual([["update:1", "3700", "Sunday, September 20: No trains."]])
  })

  it("are told of once per item, the worst change in it first, and tried again when that fails", async () => {
    const alerts = store([{}])
    await check(alerts, "2026-09-08T09:00:00")
    vi.mocked(sendStationAlert).mockResolvedValueOnce("failed").mockResolvedValueOnce("failed")
    updates = [update({ id: "update:2", category: "service" }), update()]
    await check(alerts, "2026-09-08T09:01:00", "2026-09-08T09:02:00", "2026-09-08T09:03:00")
    expect(pushes().map(([stage]) => stage)).toEqual(["update:1", "update:2", "update:1"])
  })

  it("do not repeat without a source", async () => {
    const alerts = store([{}])
    await check(alerts, "2026-09-08T09:00:00")
    updates = [update({ sourceIds: [], lineIds: [] })]
    await check(alerts, "2026-09-08T09:01:00", "2026-09-08T09:02:00", "2026-09-08T09:03:00")
    expect(pushes()).toHaveLength(1)
  })

  it("write nothing to the storage while nothing changes", async () => {
    const alerts = store([{}])
    updates = [update()]
    await check(alerts, "2026-09-08T09:00:00", "2026-09-08T09:01:00", "2026-09-08T09:02:00")
    expect(alerts.writeMemory).toHaveBeenCalledTimes(1)
  })

  it("are tried again when the push fails", async () => {
    const alerts = store([{}])
    await check(alerts, "2026-09-08T09:00:00")
    vi.mocked(sendStationAlert).mockResolvedValueOnce("failed")
    updates = [update()]
    await check(alerts, "2026-09-08T09:01:00", "2026-09-08T09:02:00", "2026-09-08T09:03:00")
    expect(pushes()).toHaveLength(2)
  })

  it("say nothing until the updates were read, and then take them as known", async () => {
    const alerts = store([{}])
    const read = updates
    updates = undefined as never
    vi.setSystemTime(new Date("2026-09-08T09:00:00+03:00"))
    vi.mocked(getServiceStatus).mockResolvedValue({ lines: [], updates: [] } as never)
    vi.mocked(getAnnouncementsState).mockResolvedValue(null)
    await runStationAlertsCheck(alerts)
    updates = [...read, update()]
    await check(alerts, "2026-09-08T09:01:00", "2026-09-08T09:02:00")
    expect(pushes()).toEqual([])
  })
})

describe("the evening before", () => {
  beforeEach(() => {
    disruptions = [works]
    updates = [update()]
  })
  const saturday = ["2026-09-12T20:00:00", "2026-09-12T20:30:00", "2026-09-12T20:31:00", "2026-09-12T22:00:00"]

  it("reminds of Sunday's works once, whatever the number of stations, and not again as they begin", async () => {
    const alerts = store([{ stationId: "3600", dayTypes: ["weekday", "night"] }, {}])
    await check(alerts, ...saturday, "2026-09-13T04:31:00", "2026-09-13T04:33:00")
    expect(pushes()).toEqual([["upcoming-announcement:abc", "3600", expect.stringContaining("Planned works on Sunday")]])
    // It waits for an offline phone until the works begin.
    expect(vi.mocked(sendStationAlert).mock.calls[0][5]).toBe(8 * 60 * 60_000)
  })

  it("does not repeat after a check that could not read the works", async () => {
    const alerts = store([{}])
    await check(alerts, "2026-09-12T20:30:00")
    disruptions = []
    await check(alerts, "2026-09-12T20:31:00")
    disruptions = [works]
    await check(alerts, "2026-09-12T20:32:00")
    expect(pushes()).toHaveLength(1)
  })

  it("says nothing to a weekend traveller, nor to one told of the works that day", async () => {
    await check(store([{ dayTypes: ["weekend"] }]), ...saturday)
    expect(pushes()).toEqual([])

    const alerts = store([{}])
    updates = []
    await check(alerts, "2026-09-12T09:00:00")
    updates = [update()]
    await check(alerts, "2026-09-12T10:00:00", ...saturday)
    expect(pushes().map(([stage]) => stage)).toEqual(["update:1"])
  })

  it("reminds of each of the works on a followed line, and of none on others", async () => {
    const other = { ...works, id: "announcement:def", fromStationId: "5800", toStationId: "5900", sourceIds: ["u2"] }
    disruptions = [works, other]
    await check(store([{ stationId: "3100", lineIds: ["2"] }]), ...saturday)
    expect(pushes().map(([stage]) => stage)).toEqual(["upcoming-announcement:abc", "upcoming-announcement:def"])

    vi.mocked(sendStationAlert).mockClear()
    await check(store([{ stationId: "9100" }]), ...saturday)
    expect(pushes()).toEqual([])
  })

  it("tries again when the push fails", async () => {
    vi.mocked(sendStationAlert).mockResolvedValueOnce("failed")
    await check(store([{}]), ...saturday)
    expect(pushes()).toHaveLength(2)
  })

  it("drops a device that is gone", async () => {
    vi.mocked(sendStationAlert).mockResolvedValue("unregistered")
    const alerts = store([{}])
    await check(alerts, ...saturday)
    expect(pushes()).toHaveLength(1)
    expect(await alerts.readSubscriptions()).toEqual([])
  })
})
