import dayjs from "dayjs"

import { logNames, Logger } from "../logs"
import { RouteItem } from "../types/rail"
import { Ride, RideAlarm, RideAlarmStop } from "../types/ride"
import { buildAlarmMovedTexts, buildAndroidAlarmMessage, buildApnAlarmData } from "../utils/alarm-utils"
import { ApnError, ApnPriority, sendApnAlarmNotification, sendApnNotification } from "../push/apns"
import { FcmErrorCode, FcmMessage, sendFcmNotification } from "../push/fcm"
import { NotificationPayload, Provider, Status } from "../types/notification"

/**
 * What became of a ride push. `transient`: the push service or the network failed this time, and the same push may
 * go through on the next tick. `permanent`: it was rejected for good (a dead device token, a malformed request), so
 * sending it again would fail the same way.
 */
export type SendResult = "sent" | "transient" | "permanent"

type NotifyFunction = (payload: NotificationPayload, route: RouteItem, logger: Logger) => Promise<SendResult>

// Apple turns the request itself down with a 4xx, which repeats on every resend (410 Unregistered, 400 BadDeviceToken,
// 413 PayloadTooLarge...). Two 4xx are passing: a 429 asks to slow down, and a 403 for the provider token makes apns.ts
// rotate the token for the next send. A 5xx or a network error (no status) is Apple's or the network's hiccup.
const APN_ROTATED_TOKEN_REASONS = new Set(["ExpiredProviderToken", "InvalidProviderToken"])

export const apnFailureKind = (error: unknown): Exclude<SendResult, "sent"> => {
  const { statusCode, reason } = (error ?? {}) as Partial<ApnError>
  if (typeof statusCode !== "number" || statusCode < 400 || statusCode >= 500 || statusCode === 429) return "transient"
  return reason && APN_ROTATED_TOKEN_REASONS.has(reason) ? "transient" : "permanent"
}

// FCM: an unregistered token, a malformed message and a token of another project fail the same way every time; anything else
// (fcm.ts already retried a 500/503 once, a failed OAuth exchange, the network) may pass on the next tick.
const FCM_PERMANENT_CODES = new Set<FcmErrorCode>([
  "messaging/registration-token-not-registered",
  "messaging/invalid-argument",
  "messaging/mismatched-credential",
])

export const fcmFailureKind = (error: unknown): Exclude<SendResult, "sent"> => {
  const code = (error as { code?: FcmErrorCode } | undefined)?.code
  return code && FCM_PERMANENT_CODES.has(code) ? "permanent" : "transient"
}

export const sendNotification = (payload: NotificationPayload, route: RouteItem, logger: Logger): Promise<SendResult> => {
  const notifiers: Record<Provider, NotifyFunction> = {
    ios: sendAppleNotification,
    android: sendAndroidNotification,
  }

  const notifier = notifiers[payload.provider]
  return notifier(payload, route, logger)
}

const sendAppleNotification = async (payload: NotificationPayload, route: RouteItem, logger: Logger) => {
  const aps = {
    timestamp: dayjs().unix(),
    event: payload.state.status === Status.arrived ? "end" : "update",
    "content-state": payload.state,
    "stale-date": payload.state.status !== Status.arrived && dayjs().add(135, "seconds").unix(),
    "dismissal-date": dayjs(route.arrivalTime)
      .add(payload.state.delay + 3, "minutes")
      .unix(),
    alert: payload.alert && {
      title: payload.alert.title,
      body: payload.alert.text,
    },
  }

  const priority: ApnPriority = payload.shouldSendImmediately ? "immediate" : "throttled"

  try {
    await sendApnNotification(payload.token, aps, priority)
    logger.info(logNames.notifications.apple.success, { payload })
    return "sent"
  } catch (error) {
    logger.error(logNames.notifications.apple.failed, { error, payload })
    return apnFailureKind(error)
  }
}

const sendAndroidNotification = async (payload: NotificationPayload, route: RouteItem, logger: Logger) => {
  const message: FcmMessage = {
    token: payload.token,
    data: {
      type: "live-ride",
      status: payload.state.status,
      delay: payload.state.delay.toString(),
      nextStationId: payload.state.nextStationId.toString(),
      ...(payload.state.platform !== undefined && { platform: payload.state.platform.toString() }),
    },
    android: {
      ttl: 90 * 1000,
      priority: "high",
    },
  }

  if (payload.alert) {
    // A stable id makes a retried or re-sent alert replace the banner instead of stacking a second one.
    message.data!.notifee = JSON.stringify({
      id: `live-ride-alert-${payload.id}`,
      title: payload.alert.title,
      body: payload.alert.text,
    })
  }

  try {
    const messageId = await sendFcmNotification(message)
    logger.info(logNames.notifications.android.success, { payload, messageId })
    return "sent"
  } catch (error) {
    const code = (error as { code?: string })?.code
    if (code !== "messaging/registration-token-not-registered") {
      logger.error(logNames.notifications.android.failed, { error, payload })
    }
    return fcmFailureKind(error)
  }
}

export const sendAlarmMovedNotification = async (
  ride: Ride,
  alarm: RideAlarm,
  route: RouteItem,
  stops: RideAlarmStop[],
  logger: Logger,
) => {
  const texts = buildAlarmMovedTexts(alarm, route, stops)
  const { title, body, failedBody } = texts

  try {
    if (ride.provider === Provider.android) {
      await sendFcmNotification(buildAndroidAlarmMessage(ride.rideId, alarm, texts, stops, Date.now()))
    } else {
      await sendApnAlarmNotification(alarm.token, {
        alert: { title, body },
        collapseId: `arrival-alarm-${ride.rideId}`,
        data: buildApnAlarmData(ride.rideId, alarm, stops, failedBody),
      })
    }

    logger.info(logNames.notifications.alarm.success, { stops, provider: ride.provider })
    return true
  } catch (error) {
    logger.error(logNames.notifications.alarm.failed, { error, stops, provider: ride.provider })
    return false
  }
}
