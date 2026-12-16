// Writes the Live Activity push fixtures for BetterRailActivityTests with apps/api's own payload builders, so the Swift
// decode tests track the server. Each fixture is the exact APNs body the server posts (captured from a stubbed fetch).
// Run from the repo root after changing a builder (`devices/auto-start.ts`, `rides/notify.ts`, `push/apns.ts`):
// `bun apps/ios/scripts/live-activity-fixtures.ts`. Output is checked in.
import { existsSync, mkdirSync, writeFileSync } from "node:fs"
import { dirname, join, relative } from "node:path"

const root = join(dirname(import.meta.path), "../../..")
const out = join(root, "apps/ios/Packages/BetterRailKit/Tests/BetterRailActivityTests/Fixtures")

// A fixed clock, so regenerating only changes the fixtures when a builder does
const NOW = Date.parse("2026-11-15T05:35:00Z")
const RealDate = Date
class FixedDate extends RealDate {
  constructor(...args: unknown[]) {
    // @ts-expect-error forwarding Date's overloads
    super(...(args.length === 0 ? [NOW] : args))
  }
  static now() {
    return NOW
  }
}
globalThis.Date = FixedDate as DateConstructor

// apns.ts signs a provider token before posting, so give it a throwaway key
const toPem = (der: ArrayBuffer) => {
  const body = btoa(String.fromCharCode(...new Uint8Array(der))).replace(/(.{64})/g, "$1\n")
  return `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`
}
const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])
process.env.APPLE_KEY_CONTENT = toPem(await crypto.subtle.exportKey("pkcs8", pair.privateKey))
process.env.APPLE_KEY_ID = "KEY1234567"
process.env.APPLE_TEAM_ID = "TEAM123456"
process.env.APPLE_BUNDLE_ID = "il.co.better-rail"

let posted: unknown[] = []
globalThis.fetch = (async (_input: unknown, init?: RequestInit) => {
  posted.push(JSON.parse(String(init?.body)))
  return new Response(null, { status: 200 })
}) as unknown as typeof fetch

const { buildActivityStartPayload } = await import("../../api/src/devices/auto-start")
const { sendApnNotification } = await import("../../api/src/push/apns")
const { sendNotification } = await import("../../api/src/rides/notify")
const { buildNotifications } = await import("../../api/src/utils/ride-utils")
const { Provider, Status } = await import("../../api/src/types/notification")
const { LanguageCode } = await import("../../api/src/locales/i18n")
type RailApiRouteItem = import("../../api/src/types/rail-response").RailApiRouteItem
type RecurringRide = import("../../api/src/types/device").RecurringRide
type NotificationPayload = import("../../api/src/types/notification").NotificationPayload
type RouteItem = import("../../api/src/types/rail").RouteItem
type Ride = import("../../api/src/types/ride").Ride
type Logger = import("../../api/src/logs").Logger

const capture = async (send: () => Promise<unknown>) => {
  posted = []
  await send()
  if (posted.length !== 1) throw new Error(`expected one APNs post, got ${posted.length}`)
  return posted[0]
}

// Hof HaCarmel → Tel Aviv Savidor (change) → Jerusalem Yitzhak Navon. The second train has no live position.
const travel = {
  departureTime: "2026-11-15T07:45:00",
  arrivalTime: "2026-11-15T09:31:00",
  freeSeats: 0,
  travelMessages: [],
  trains: [
    {
      trainNumber: 131,
      orignStation: 2300,
      destinationStation: 3700,
      originPlatform: 2,
      destPlatform: 3,
      freeSeats: 0,
      arrivalTime: "2026-11-15T08:41:00",
      departureTime: "2026-11-15T07:45:00",
      stopStations: [
        { stationId: 2800, arrivalTime: "2026-11-15T08:05:00", departureTime: "2026-11-15T08:06:00", platform: 1, crowded: 0 },
        { stationId: 3100, arrivalTime: "2026-11-15T08:20:00", departureTime: "2026-11-15T08:21:00", platform: 2, crowded: 0 },
      ],
      handicap: 0,
      crowded: 0,
      trainPosition: { calcDiffMinutes: 3 },
      routeStations: [
        { stationId: 2300, arrivalTime: "07:45", platform: 2, crowded: 0 },
        { stationId: 2800, arrivalTime: "08:05", platform: 1, crowded: 0 },
        { stationId: 3100, arrivalTime: "08:20", platform: 2, crowded: 0 },
        { stationId: 3700, arrivalTime: "08:41", platform: 3, crowded: 0 },
        { stationId: 4600, arrivalTime: "08:55", platform: 1, crowded: 0 },
      ],
      visaWagonData: null,
    },
    {
      trainNumber: 7031,
      orignStation: 3700,
      destinationStation: 680,
      originPlatform: 5,
      destPlatform: 1,
      freeSeats: 0,
      arrivalTime: "2026-11-15T09:31:00",
      departureTime: "2026-11-15T08:52:00",
      stopStations: [
        { stationId: 8600, arrivalTime: "2026-11-15T09:05:00", departureTime: "2026-11-15T09:06:00", platform: 1, crowded: 0 },
      ],
      handicap: 0,
      crowded: 0,
      trainPosition: null,
      routeStations: [
        { stationId: 3700, arrivalTime: "08:52", platform: 5, crowded: 0 },
        { stationId: 8600, arrivalTime: "09:05", platform: 1, crowded: 0 },
        { stationId: 680, arrivalTime: "09:31", platform: 1, crowded: 0 },
      ],
      visaWagonData: null,
    },
  ],
} as unknown as RailApiRouteItem

const recurringRide: RecurringRide = {
  id: "0b8d6c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e",
  originId: 2300,
  destinationId: 680,
  viaStationId: 3700,
  departureTime: "07:45",
  days: [0],
  leadMinutes: 10,
  mode: "auto",
  enabled: true,
  skipDates: [],
}

const pushToStart = await capture(async () => {
  const texts = { title: "Your ride started", body: "Platform 2" }
  const payload = buildActivityStartPayload(recurringRide, travel, texts, NOW)
  if (!payload) throw new Error("the fixture route doesn't fit in a push")
  await sendApnNotification("push-to-start-token", payload.aps, "immediate")
})

// The same ride as the server tracks it (`types/rail.ts`, times in ms); the first train has a forecast at the change
const israel = (time: string) => Date.parse(`2026-11-15T${time}+02:00`)
const stop = (stationId: number, stationName: string, arrival: string, departure: string) => ({
  stationId,
  stationName,
  platform: 1,
  arrivalTime: israel(arrival),
  departureTime: israel(departure),
})
const route: RouteItem = {
  delay: 3,
  isExchange: true,
  duration: israel("09:31:00") - israel("07:45:00"),
  departureTime: israel("07:45:00"),
  arrivalTime: israel("09:31:00"),
  trains: [
    {
      trainNumber: 131,
      originStationId: 2300,
      originStationName: "Haifa Hof HaKarmel",
      destinationStationId: 3700,
      destinationStationName: "Tel Aviv - Savidor Center",
      departureTime: israel("07:45:00"),
      arrivalTime: israel("08:41:00"),
      originPlatform: 2,
      destinationPlatform: 3,
      stopStations: [stop(2800, "Binyamina", "08:05:00", "08:06:00")],
      lastStop: "Herzliya",
      delay: 3,
      stationDelays: { 3700: 5 },
    },
    {
      trainNumber: 7031,
      originStationId: 3700,
      originStationName: "Tel Aviv - Savidor Center",
      destinationStationId: 680,
      destinationStationName: "Jerusalem - Yitzhak Navon",
      departureTime: israel("08:52:00"),
      arrivalTime: israel("09:31:00"),
      originPlatform: 5,
      destinationPlatform: 1,
      stopStations: [stop(8600, "Ben Gurion Airport", "09:05:00", "09:06:00")],
      lastStop: "Jerusalem - Yitzhak Navon",
      delay: 2,
    },
  ],
}
const ride = {
  rideId: "ride-1",
  token: "update-token",
  provider: Provider.ios,
  locale: LanguageCode.en,
  departureDate: "2026-11-15T07:45:00",
  originId: 2300,
  destinationId: 680,
  trains: [131, 7031],
  stationForecasts: true,
  lastNotificationId: 0,
} as Ride

// The production state builders (`buildNotifications`), each posted as the ride would post it
const notifications = buildNotifications(route, ride, false)
const pick = (description: string, match: (notification: NotificationPayload) => boolean) => {
  const notification = notifications.find(match)
  if (!notification) throw new Error(`no ${description} notification`)
  return notification
}
const silent = { info() {}, warn() {}, error() {}, child: () => silent } as Logger
const send = (notification: NotificationPayload) => capture(() => sendNotification(notification, route, silent))

const fixtures: Record<string, unknown> = {
  "push-to-start": pushToStart,
  "update-wait-for-train": await send(pick("get-on", (n) => n.state.status === Status.waitForTrain && !!n.alert)),
  "update-in-transit": await send(pick("next station", (n) => n.state.status === Status.inTransit && !n.alert)),
  "update-get-off": await send(pick("get-off", (n) => n.state.status === Status.getOff)),
  // At the change: counts down to the next train's departure, from its platform
  "update-in-exchange": await send(pick("change", (n) => n.state.status === Status.inExchange && !n.alert)),
  "end-arrived": await send(pick("arrival", (n) => n.state.status === Status.arrived)),
}

mkdirSync(out, { recursive: true })
const files = Object.entries(fixtures).map(([name, body]) => {
  const path = join(out, `live-activity-${name}.json`)
  writeFileSync(path, `${JSON.stringify(body, null, 2)}\n`)
  console.log(`wrote ${relative(root, path)}`)
  return path
})

const oxfmt = join(root, "node_modules/.bin/oxfmt")
if (existsSync(oxfmt)) Bun.spawnSync([oxfmt, ...files], { cwd: root, stdout: "inherit", stderr: "inherit" })
