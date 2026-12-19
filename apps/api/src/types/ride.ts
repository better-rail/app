import { z } from "zod"
import dayjs from "dayjs"

import { Provider } from "./notification"
import { LanguageCode } from "../locales/i18n"
import { stationsObject } from "../data/stations"

// Client arrays need an upper bound: zod only rejects an oversized array before walking its elements when it has
// one, so an unbounded array of bad values builds an issue per element (GHSA-mrhx-c7xc-m3w5).
const MAX_ROUTE_TRAINS = 11

export const RideRequestSchema = z.object({
  token: z.string().min(1),
  provider: z.enum(Provider),
  departureDate: z.string().refine((value) => dayjs(value).isValid(), { error: "Departure date isn't valid" }),
  originId: z.number().refine((value) => stationsObject[value], { error: "Origin station doesn't exist" }),
  destinationId: z.number().refine((value) => stationsObject[value], { error: "Destination station doesn't exist" }),
  trains: z.number().array().nonempty().max(MAX_ROUTE_TRAINS),
  locale: z.enum(LanguageCode),
  viaStationId: z
    .number()
    .refine((value) => stationsObject[value], { error: "Via station doesn't exist" })
    .optional(),
  /** Sent by v3+ apps, which count down with per-station forecasts; older apps get the train's single delay */
  stationForecasts: z.boolean().optional(),
})

export type RideRequest = z.infer<typeof RideRequestSchema>

/** `POST /ride/push-start`: the ride's trains and the device's push-to-start token, which `token` carries */
export const PushStartRequestSchema = RideRequestSchema.omit({ provider: true }).extend({
  // APNs tokens are hex
  token: z.string().regex(/^[0-9a-f]{32,512}$/i),
  /** Names the started activity, so the app knows the activity its request started */
  scheduleId: z.uuid().optional(),
})

export const RideAlarmRequestSchema = z.object({
  // The app's own APNs token: the ride token belongs to the Live Activity, whose pushes never reach app code.
  token: z.string().min(1),
  alarmId: z.uuid(),
  leadMinutes: z.number().int().min(1).max(30),
  locale: z.enum(LanguageCode),
  /** The trains to ring before getting off, by their index in the route: a transfer, the destination, or both */
  stops: z.number().int().min(0).max(10).array().nonempty().max(MAX_ROUTE_TRAINS),
})

export type RideAlarmRequest = z.infer<typeof RideAlarmRequestSchema>

export const RideAlarmStopSchema = z.object({
  /** The train the rider gets off, by its index in the route */
  train: z.number(),
  /** When the alarm on the device rings, in ms */
  fireDate: z.number(),
})

export type RideAlarmStop = z.infer<typeof RideAlarmStopSchema>

export const RideAlarmSchema = RideAlarmRequestSchema.extend({
  stops: RideAlarmStopSchema.array(),
})

export type RideAlarm = z.infer<typeof RideAlarmSchema>

export const RideSchema = RideRequestSchema.extend({
  rideId: z.string().min(1),
  lastNotificationId: z.number(),
  alarm: RideAlarmSchema.optional(),
})

export type Ride = z.infer<typeof RideSchema>
