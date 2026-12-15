/**
 * ride-tracker.test.ts — a failed ride push: which ones the tracker sends again on the next tick, and which it drops.
 *
 * One direct train, no stops in between. Its notifications, by id:
 *   1 get on (alert)          departure - 1 min
 *   2 in transit              departure + 1 min
 *   3 prepare to get off (alert) arrival - 3 min
 *   4 get off (alert)         arrival - 1 min
 *   5 arrived (ends the ride) arrival
 */
import { afterEach, beforeEach, describe, expect, setSystemTime, spyOn, test } from "bun:test"

import * as requests from "../../src/requests"
import * as notify from "../../src/rides/notify"
import { logger } from "../../src/logs"
import { RideTracker } from "../../src/rides/tracker"
import { LanguageCode } from "../../src/locales/i18n"
import { NotificationPayload, Provider, Status } from "../../src/types/notification"
import { RouteItem } from "../../src/types/rail"
import { Ride } from "../../src/types/ride"
import { partiallyMock } from "./helpers/types"
import { minutesInMs } from "./helpers/utils"

const DEPARTURE = Date.parse("2026-12-15T08:00:00Z")
const ARRIVAL = DEPARTURE + minutesInMs(10)
const at = (minutesFromDeparture: number) => new Date(DEPARTURE + minutesInMs(minutesFromDeparture))

const route = partiallyMock<RouteItem>({
  delay: 0,
  isExchange: false,
  duration: ARRIVAL - DEPARTURE,
  departureTime: DEPARTURE,
  arrivalTime: ARRIVAL,
  trains: [
    {
      trainNumber: 101,
      departureTime: DEPARTURE,
      arrivalTime: ARRIVAL,
      delay: 0,
      originStationId: 10,
      originPlatform: 2,
      lastStop: "Tel Aviv - Savidor Center",
      destinationStationId: 30,
      destinationStationName: "Tel Aviv - Savidor Center",
      destinationPlatform: 3,
      stopStations: [],
    },
  ],
})

const buildRide = () =>
  partiallyMock<Ride>({
    rideId: "ride-1",
    token: "device-token",
    provider: Provider.ios,
    locale: LanguageCode.en,
    originId: "10",
    destinationId: "30",
    departureDate: new Date(DEPARTURE).toISOString(),
    trains: [101],
    lastNotificationId: 0,
  })

type Result = Awaited<ReturnType<typeof notify.sendNotification>>

let sent: NotificationPayload[]
let results: Result[]
const originalEnv = process.env.NODE_ENV

beforeEach(() => {
  process.env.NODE_ENV = "production"
  sent = []
  results = []
  spyOn(requests, "getRouteForRide").mockImplementation(async () => structuredClone(route))
  spyOn(notify, "sendNotification").mockImplementation(async (payload) => {
    sent.push(payload)
    return results.shift() ?? "sent"
  })
  for (const method of ["log", "info", "warn", "error"] as const) spyOn(console, method).mockImplementation(() => {})
})

afterEach(() => {
  process.env.NODE_ENV = originalEnv
  setSystemTime()
})

const startRide = async () => {
  setSystemTime(at(-5))
  return RideTracker.create(buildRide(), logger)
}

const tick = (tracker: RideTracker, minutesFromDeparture: number) => {
  setSystemTime(at(minutesFromDeparture))
  return tracker.tick(at(minutesFromDeparture))
}

describe("a failed push", () => {
  test("of an alert is sent again, alert and all, on the next tick", async () => {
    const tracker = await startRide()
    results = ["transient"]

    expect(await tick(tracker, -1)).toEqual({ ended: false })
    expect(tracker.ride.lastNotificationId).toBe(0)

    expect(await tick(tracker, -0.5)).toEqual({ ended: false })
    expect(sent.map((payload) => payload.id)).toEqual([1, 1])
    expect(sent[1].alert?.title).toBe(sent[0].alert!.title)
    expect(sent[1].shouldSendImmediately).toBe(true)
    expect(sent[1].state.status).toBe(Status.waitForTrain)
    expect(tracker.ride.lastNotificationId).toBe(1)
    expect(tracker.state().failedSend).toBeUndefined()
  })

  test("is still resent after the ride is evicted and restored", async () => {
    const tracker = await startRide()
    results = ["transient"]
    await tick(tracker, -1)

    const restored = RideTracker.restore(structuredClone(tracker.state()), logger)
    await tick(restored, -0.5)

    expect(sent.map((payload) => [payload.id, Boolean(payload.alert)])).toEqual([
      [1, true],
      [1, true],
    ])
  })

  test("of an alert is dropped once the next notification is due", async () => {
    const tracker = await startRide()
    results = ["transient"]
    await tick(tracker, -1)

    // The train left: the in-transit update is due, and the get-on alert is no longer timely.
    await tick(tracker, 1)
    expect(sent.map((payload) => payload.id)).toEqual([1, 2])
    expect(sent[1].alert).toBeUndefined()
    expect(tracker.ride.lastNotificationId).toBe(2)

    await tick(tracker, 2)
    expect(sent.filter((payload) => payload.alert)).toHaveLength(1)
  })

  test("of a state update without an alert is not queued again", async () => {
    const tracker = await startRide()
    await tick(tracker, -1)
    results = ["transient"]
    await tick(tracker, 1)

    expect(tracker.ride.lastNotificationId).toBe(2)
    expect(tracker.state().failedSend).toBeUndefined()

    // The next tick refreshes the current state, as it does after a sent push.
    await tick(tracker, 2)
    expect(sent.map((payload) => payload.id)).toEqual([1, 2, 2])
    expect(sent[2].alert).toBeUndefined()
    expect(sent[2].shouldSendImmediately).toBeUndefined()
  })

  test("rejected for good (a dead token) is not sent again", async () => {
    const tracker = await startRide()
    results = ["permanent"]
    await tick(tracker, -1)

    expect(tracker.ride.lastNotificationId).toBe(1)
    await tick(tracker, -0.5)
    expect(sent.map((payload) => payload.id)).toEqual([1, 1])
    expect(sent[1].alert).toBeUndefined()
  })

  test("is tried at most three times", async () => {
    const tracker = await startRide()
    results = ["transient", "transient", "transient"]

    await tick(tracker, -1)
    await tick(tracker, -0.75)
    expect(tracker.ride.lastNotificationId).toBe(0)
    await tick(tracker, -0.5)
    expect(tracker.ride.lastNotificationId).toBe(1)
    expect(tracker.state().failedSend).toBeUndefined()

    await tick(tracker, -0.25)
    expect(sent.map((payload) => [payload.id, Boolean(payload.alert)])).toEqual([
      [1, true],
      [1, true],
      [1, true],
      [1, false],
    ])
  })

  test("of the last notification is resent, and the ride ends when it keeps failing", async () => {
    const tracker = await startRide()
    results = ["transient", "transient", "transient"]

    expect(await tick(tracker, 10)).toEqual({ ended: false })
    expect(sent[0].state.status).toBe(Status.arrived)
    expect(await tick(tracker, 11)).toEqual({ ended: false })
    expect(await tick(tracker, 12)).toEqual({ ended: true })
    expect(sent.map((payload) => payload.id)).toEqual([5, 5, 5])
  })

  test("of the last notification ends the ride once a resend goes through", async () => {
    const tracker = await startRide()
    results = ["transient"]

    expect(await tick(tracker, 10)).toEqual({ ended: false })
    expect(await tick(tracker, 11)).toEqual({ ended: true })
  })

  test("of the last notification rejected for good ends the ride", async () => {
    const tracker = await startRide()
    results = ["permanent"]

    expect(await tick(tracker, 10)).toEqual({ ended: true })
    expect(sent).toHaveLength(1)
  })
})

describe("failure kinds", () => {
  test("APNs: a dead token or a malformed request is permanent", () => {
    expect(notify.apnFailureKind({ statusCode: 410, reason: "Unregistered" })).toBe("permanent")
    expect(notify.apnFailureKind({ statusCode: 410, reason: "ExpiredToken" })).toBe("permanent")
    expect(notify.apnFailureKind({ statusCode: 400, reason: "BadDeviceToken" })).toBe("permanent")
    expect(notify.apnFailureKind({ statusCode: 400, reason: "DeviceTokenNotForTopic" })).toBe("permanent")
    expect(notify.apnFailureKind({ statusCode: 413, reason: "PayloadTooLarge" })).toBe("permanent")
  })

  test("APNs: a server error, throttling, a rotated provider token or a network error is transient", () => {
    expect(notify.apnFailureKind({ statusCode: 500, reason: "InternalServerError" })).toBe("transient")
    expect(notify.apnFailureKind({ statusCode: 503, reason: "ServiceUnavailable" })).toBe("transient")
    expect(notify.apnFailureKind({ statusCode: 429, reason: "TooManyRequests" })).toBe("transient")
    expect(notify.apnFailureKind({ statusCode: 403, reason: "ExpiredProviderToken" })).toBe("transient")
    expect(notify.apnFailureKind(new TypeError("fetch failed"))).toBe("transient")
    expect(notify.apnFailureKind(undefined)).toBe("transient")
  })

  test("FCM: an unregistered token or an invalid message is permanent, the rest transient", () => {
    expect(notify.fcmFailureKind({ code: "messaging/registration-token-not-registered" })).toBe("permanent")
    expect(notify.fcmFailureKind({ code: "messaging/invalid-argument" })).toBe("permanent")
    expect(notify.fcmFailureKind({ code: "messaging/server-unavailable" })).toBe("transient")
    expect(notify.fcmFailureKind({ code: "messaging/internal-error" })).toBe("transient")
    expect(notify.fcmFailureKind({ code: "messaging/authentication-error" })).toBe("transient")
    expect(notify.fcmFailureKind(new TypeError("fetch failed"))).toBe("transient")
  })
})
