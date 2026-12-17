/**
 * ride-tracker.test.ts — a ride alert whose push failed is sent again (#1057), and a ride follows the clock unless
 * the server is asked for test rides (TEST_RIDE_STATES).
 */
import { afterEach, expect, mock, setSystemTime, spyOn, test } from "bun:test"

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
      stopStations: [],
    },
  ],
})

const ride = partiallyMock<Ride>({
  rideId: "ride-1",
  token: "device-token",
  provider: Provider.ios,
  locale: LanguageCode.en,
  trains: [101],
  lastNotificationId: 0,
})

const originalEnv = process.env.NODE_ENV

afterEach(() => {
  process.env.NODE_ENV = originalEnv
  delete process.env.TEST_RIDE_STATES
  setSystemTime()
  mock.restore()
})

/** A tracker for the ride, with its route and pushes stubbed; `sent` fills with what it pushes. */
const track = async (now: Date) => {
  for (const method of ["log", "info", "warn", "error"] as const) spyOn(console, method).mockImplementation(() => {})
  spyOn(requests, "getRouteForRide").mockImplementation(async () => structuredClone(route))
  const sent: NotificationPayload[] = []
  spyOn(notify, "sendNotification").mockImplementation(async (payload) => {
    sent.push(payload)
    return "sent"
  })
  setSystemTime(now)
  return { tracker: await RideTracker.create(ride, logger), sent }
}

test("a ride follows the clock wherever the server runs: no state goes out before it is due", async () => {
  process.env.NODE_ENV = "preview"
  const { tracker, sent } = await track(at(-20))

  // Once a minute, and the get-on alert is twenty minutes away: until then the rider is waiting for the train
  const next = tracker.nextTickAt(at(-20).getTime())
  expect(next - at(-20).getTime()).toBeGreaterThan(0)
  expect(next - at(-20).getTime()).toBeLessThanOrEqual(minutesInMs(1))
  await tracker.tick(at(-19))
  await tracker.tick(at(-18))
  expect(sent.map((payload) => [payload.id, payload.state.status])).toEqual([
    [0, Status.waitForTrain],
    [0, Status.waitForTrain],
  ])

  // A train that left hours ago can't be ridden
  setSystemTime(at(240))
  expect(RideTracker.create(ride, logger)).rejects.toThrow()
})

test("asked for test rides, a ride sends its next state every fifteen seconds, whatever the time", async () => {
  process.env.NODE_ENV = "production"
  process.env.TEST_RIDE_STATES = "true"
  // Four hours after the train arrived: a test ride starts all the same
  const { tracker, sent } = await track(at(240))

  expect(tracker.nextTickAt(at(240).getTime())).toBe(at(240).getTime() + 15_000)
  await tracker.tick(at(240))
  await tracker.tick(at(240.25))
  expect(sent.map((payload) => payload.id)).toEqual([1, 2])
})

test("a get-on alert whose push failed is sent again, alert and all, on the next tick", async () => {
  process.env.NODE_ENV = "production"
  for (const method of ["log", "info", "warn", "error"] as const) spyOn(console, method).mockImplementation(() => {})
  spyOn(requests, "getRouteForRide").mockImplementation(async () => structuredClone(route))
  const sent: NotificationPayload[] = []
  const results = ["transient"] as const
  spyOn(notify, "sendNotification").mockImplementation(async (payload) => {
    sent.push(payload)
    return results[sent.length - 1] ?? "sent"
  })

  setSystemTime(at(-5))
  const tracker = await RideTracker.create(ride, logger)

  // The get-on alert is due a minute before departure. Its push fails, so the next tick comes 15 seconds later.
  setSystemTime(at(-0.5))
  await tracker.tick(at(-0.5))
  expect(tracker.nextTickAt(at(-0.5).getTime())).toBe(at(-0.25).getTime())

  setSystemTime(at(-0.25))
  await tracker.tick(at(-0.25))
  expect(sent.map((payload) => [payload.id, payload.alert?.title])).toEqual([
    [1, sent[0].alert!.title],
    [1, sent[0].alert!.title],
  ])
  expect(sent[0].alert).toBeDefined()
  expect(tracker.ride.lastNotificationId).toBe(1)
})
