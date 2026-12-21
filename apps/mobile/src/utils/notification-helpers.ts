import * as Notifications from "expo-notifications"
import * as TaskManager from "expo-task-manager"
import { Platform } from "react-native"
import { RideApi } from "@/services/api/ride-api"
import type { RouteItem } from "@/services/api/rail-api.types"
import { ArrivalAlarmPush, getArrivalAlarm, isArrivalAlarmSupported, moveArrivalAlarm } from "./arrival-alarm-native"
import { RideStartError } from "./helpers/ride-errors"
import { isStationAlertPayload } from "./helpers/open-station-alert"
import { isDelayGuardPayload } from "./helpers/open-delay-guard"
import { DELAY_GUARD_CHANNEL, STATION_ALERTS_CHANNEL } from "./push-channels"
import { getDevicePushTokenWithAuthRetry } from "./helpers/push-token-auth-retry"
import { trackEvent } from "@/services/analytics"
import { serverBaseURL } from "@/config/api-config"
import { extractFcmData, isLiveRideSupported, liveRideNotifications, postAndroidAlert } from "@/modules/live-ride"
import { consumeNativeStopHandled, setApiBaseUrl, setRideId } from "./storage/background-storage"
import { postAndroidReminder, RECURRING_RIDE_TYPE, shouldPresentNotification } from "./recurring-ride-notifications"
import { startAutoStartedRide } from "./auto-started-ride"

const rideApi = new RideApi()
let tokenSubscription: Notifications.Subscription | undefined

// expo-notifications is the sole FCM receiver on Android. Live-ride updates arrive as
// data-only FCM messages; LiveRideNotificationModule owns all display, so suppress
// expo-notifications from rendering anything itself (prevents an empty/duplicate notification).
// A recurring ride reminder is the exception: it shows while the app is open too. So do station
// alerts and Delay Notifications: plain APNs alerts on iOS, and on Android the local notification
// the app posts for the data message (not the data message itself).
Notifications.setNotificationHandler({
  handleNotification: async (notification) => {
    const show = shouldPresentNotification(notification) || shouldPresentAlert(notification)
    return { shouldShowBanner: show, shouldShowList: show, shouldPlaySound: show, shouldSetBadge: false }
  },
})

export { DELAY_GUARD_CHANNEL, STATION_ALERTS_CHANNEL }

/** Whether a notification is a station alert or a Delay Notification that should show while the app is open. */
const shouldPresentAlert = (notification: Notifications.Notification) => {
  const data = notification.request.content.data
  if (!isStationAlertPayload(data) && !isDelayGuardPayload(data)) return false
  return Platform.OS === "ios" || (notification.request.trigger as { type?: string } | null)?.type !== "push"
}

const BACKGROUND_LIVE_RIDE_TASK = "better-rail-live-ride-notification"
const BACKGROUND_ARRIVAL_ALARM_TASK = "better-rail-arrival-alarm-notification"

const recentFcmPushes = new Map<string, number>()

export const _resetFcmDeduplication = () => {
  recentFcmPushes.clear()
}

const isDuplicateFcmData = (data: Record<string, string>): boolean => {
  const id = data.messageId ?? data["google.message_id"] ?? data.id ?? `${data.type}:${JSON.stringify(data)}`
  const now = Date.now()
  for (const [key, ts] of recentFcmPushes) {
    if (now - ts > 5000) recentFcmPushes.delete(key)
  }
  if (recentFcmPushes.has(id)) return true
  recentFcmPushes.set(id, now)
  return false
}

const handleFcmData = async (data: Record<string, string> | null): Promise<void> => {
  if (!data || isDuplicateFcmData(data)) return
  if (data.type === "live-ride") {
    if (!isLiveRideSupported()) return
    await liveRideNotifications.processIncomingPush(data)
    return
  }
  if (data.type === "arrival-alarm") {
    await handleAndroidArrivalAlarmPush(data)
    return
  }
  if (data.type === RECURRING_RIDE_TYPE) {
    await postAndroidReminder(data)
    return
  }
  if (data.type === "auto-start-ride") {
    await startAutoStartedRide(data)
    return
  }
  if (isStationAlertPayload(data)) {
    await postAndroidServerAlert(data, STATION_ALERTS_CHANNEL)
    return
  }
  if (isDelayGuardPayload(data)) {
    await postAndroidServerAlert(data, DELAY_GUARD_CHANNEL)
  }
}

/**
 * A server alert on Android (station alert, Delay Notifications): it arrives as a data message whose `notifee`
 * field holds the words, and is posted as a local notification carrying the rest for the tap, which reaches the
 * expo-notifications response listener as it does on iOS.
 */
const postAndroidServerAlert = async (data: Record<string, string>, channelId: string) => {
  if (!data.notifee) return
  const { notifee: words, ...payload } = data
  let text: { title?: string; body?: string }
  try {
    text = JSON.parse(words)
  } catch {
    return
  }
  if (!text.title) return
  await Notifications.scheduleNotificationAsync({
    content: { title: text.title, body: text.body, data: payload },
    trigger: { channelId },
  })
}

// Defined at module scope so it registers when index.js loads this file — including when
// the app is woken from a killed/background state to process a live-ride data message.
TaskManager.defineTask(BACKGROUND_LIVE_RIDE_TASK, async ({ data, error }) => {
  if (error) return
  await handleFcmData(extractFcmData(data))
})

const ARRIVAL_ALARM_UPDATES_CHANNEL = "better-rail-alarm-updates"

const isPushStops = (stops: unknown): stops is ArrivalAlarmPush["stops"] =>
  Array.isArray(stops) && stops.every((stop) => typeof stop?.train === "number" && typeof stop?.fireDate === "number")

const parseStops = (json: string | undefined) => {
  try {
    const stops = JSON.parse(json ?? "")
    return isPushStops(stops) ? stops : undefined
  } catch {
    return undefined
  }
}

// Android: the server sends a data message when the arrival time changed. Move the alarm, then tell
// the rider quietly, like the passive notification iOS shows.
const handleAndroidArrivalAlarmPush = async (data: Record<string, string>) => {
  const stops = parseStops(data.stops)
  if (!data.rideId || !data.alarmId || !stops?.length) return
  const push = { rideId: data.rideId, alarmId: data.alarmId, stops }

  // A push for an alarm the rider turned off or changed, or whose stops all rang.
  const current = await getArrivalAlarm().catch(() => null)
  if (current?.alarmId !== push.alarmId || !current.stops.some((stop) => stop.status === "scheduled")) return

  const moved = await moveArrivalAlarm(push).catch(() => false)
  await postAndroidAlert({
    tag: `arrival-alarm-${push.rideId}`,
    channelId: ARRIVAL_ALARM_UPDATES_CHANNEL,
    title: data.title,
    body: moved ? data.body : data.failedBody,
    // Pointless once the last alarm rang.
    timeoutMs: Math.max(Math.max(...stops.map((stop) => stop.fireDate)) * 1000 - Date.now(), 60 * 1000),
  })
}

// Finds the `alarm` object of an arrival-alarm push, wherever expo-notifications nested it.
const findArrivalAlarmPush = (raw: unknown, depth = 0): ArrivalAlarmPush | null => {
  if (!raw || typeof raw !== "object" || depth > 5) return null
  const alarm = (raw as Record<string, unknown>).alarm as Record<string, unknown> | undefined
  if (alarm && typeof alarm.rideId === "string" && typeof alarm.alarmId === "string" && isPushStops(alarm.stops)) {
    return alarm as ArrivalAlarmPush
  }

  for (const value of Object.values(raw)) {
    const found = findArrivalAlarmPush(value, depth + 1)
    if (found) return found
  }
  return null
}

// iOS: the arrival-alarm push also wakes a suspended app, a fallback for when the notification
// service extension couldn't move the alarm. Moving it twice to the same time is harmless.
TaskManager.defineTask(BACKGROUND_ARRIVAL_ALARM_TASK, async ({ data, error }) => {
  if (error || Platform.OS !== "ios") return
  const push = findArrivalAlarmPush(data)
  if (push) {
    await moveArrivalAlarm(push).catch(() => {})
  }
})

export const configureNotifications = async () => {
  if (Platform.OS === "ios" && isArrivalAlarmSupported()) {
    await Notifications.registerTaskAsync(BACKGROUND_ARRIVAL_ALARM_TASK)
  }

  if (Platform.OS === "android") {
    // Awaited: Android 13+ shows the notification permission prompt only once a channel exists,
    // and the alerts' channels have to be there before the first alert arrives.
    await Promise.all([
      Notifications.setNotificationChannelAsync("better-rail", {
        name: "Better Rail",
        importance: Notifications.AndroidImportance.HIGH,
      }),
      Notifications.setNotificationChannelAsync(STATION_ALERTS_CHANNEL, {
        name: "Station alerts",
        description: "Disruptions at the stations you follow",
        importance: Notifications.AndroidImportance.HIGH,
      }),
      Notifications.setNotificationChannelAsync(DELAY_GUARD_CHANNEL, {
        name: "Delay Notifications",
        description: "Your usual trains running late",
        importance: Notifications.AndroidImportance.HIGH,
      }),
    ])

    // Background / killed: expo-notifications wakes the JS task defined at module scope. Every device needs it
    // for the recurring ride reminders; handleFcmData skips live-ride messages a device can't show.
    await Notifications.registerTaskAsync(BACKGROUND_LIVE_RIDE_TASK)

    if (isArrivalAlarmSupported()) {
      await Notifications.setNotificationChannelAsync(ARRIVAL_ALARM_UPDATES_CHANNEL, {
        name: "Better Rail Alarm Updates",
        importance: Notifications.AndroidImportance.LOW,
        vibrationPattern: [0],
        enableVibrate: false,
      })
    }

    // Foreground: data messages are delivered to this listener rather than the task.
    Notifications.addNotificationReceivedListener((notification) => {
      handleFcmData(extractFcmData(notification))?.catch(() => {})
    })
  }
}

export const getPermissionState = () => liveRideNotifications.checkPermissions()

export const startRideNotifications = async (route: RouteItem): Promise<string> => {
  if (!isLiveRideSupported()) {
    throw new RideStartError("unsupported", "Live notifications are only supported on Android")
  }

  // Getting a push token can fail on its own (no Play Services, FCM unreachable), so mark it as its own stage.
  let token: string
  try {
    const pushToken = await getDevicePushTokenWithAuthRetry(Notifications.getDevicePushTokenAsync, (outcome) =>
      trackEvent("push_token_auth_retry", { outcome }),
    )
    token = String(pushToken.data)
  } catch (error) {
    throw new RideStartError("push_token", "Couldn't get a device push token", { cause: error })
  }

  await setApiBaseUrl(serverBaseURL)

  const rideId = await rideApi.startRide(route, token)

  tokenSubscription?.remove()
  tokenSubscription = Notifications.addPushTokenListener((newToken) => {
    rideApi.updateRideToken(rideId, String(newToken.data))
  })

  try {
    await setRideId(rideId)
    await liveRideNotifications.start(route)
  } catch (error) {
    // The server already created the ride, so end it and drop everything we stored for it. Settle
    // both: one failing must not skip the other, nor replace the tagged error the reporter needs.
    await Promise.allSettled([cancelNotifications(), rideApi.endRide(rideId)])
    throw new RideStartError("notification", "Couldn't display the live ride notification", { cause: error })
  }

  return rideId
}

export const cancelNotifications = async () => {
  if (tokenSubscription) {
    tokenSubscription.remove()
    tokenSubscription = undefined
  }

  await liveRideNotifications.stop()
}

export const endRideNotifications = async (rideId: string) => {
  await cancelNotifications()
  return (await consumeNativeStopHandled(rideId)) || rideApi.endRide(rideId)
}

export default {
  startRideNotifications,
  endRideNotifications,
  cancelNotifications,
  getPermissionState,
}
