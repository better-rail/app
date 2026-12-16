/**
 * ride-tracker.test.ts — a ride alert whose push failed is sent again (#1057).
 */
import { afterEach, expect, mock, setSystemTime, spyOn, test } from "bun:test"

import * as requests from "../../src/requests"
import * as notify from "../../src/rides/notify"
import { logger } from "../../src/logs"
import { RideTracker } from "../../src/rides/tracker"
import { LanguageCode } from "../../src/locales/i18n"
import { NotificationPayload, Provider } from "../../src/types/notification"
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
  setSystemTime()
  mock.restore()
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
