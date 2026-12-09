import dayjs from "dayjs"
import { addMinutes, millisecondsToMinutes } from "date-fns"
import { isEqual, last, isNumber, head } from "lodash"

import { Ride, RideRequest } from "../types/ride"
import { localizedDifference } from "./date-utils"
import { RouteItem, RouteTrain } from "../types/rail"
import { LanguageCode, translate } from "../locales/i18n"
import { NotificationPayload } from "../types/notification"
import {
  buildGetOnTrainNotifications,
  buildNextStationNotifications,
  buildGetOffTrainNotifications,
  notificationDueAt,
} from "./notify-utils"
import { arrivalDelay, departureDelay } from "./station-delay"

const SAFE_DURATION_MINS = 3

export const buildRide = (ride: RideRequest): Ride => {
  const rideId = crypto.randomUUID()

  return {
    ...ride,
    rideId,
    lastNotificationId: 0,
  }
}

export const getSelectedRide = (routes: RouteItem[], ride: Ride) => {
  return routes.find((route) =>
    isEqual(
      route.trains.map((train) => train.trainNumber),
      ride.trains,
    ),
  )
}

export const isFirstTrain = (trains: RouteTrain[], train: RouteTrain) => {
  return head(trains)?.trainNumber === train.trainNumber
}

export const isLastTrain = (trains: RouteTrain[], train: RouteTrain) => {
  return last(trains)?.trainNumber === train.trainNumber
}

export const exchangeTrainPrompt = (trains: RouteTrain[], gotOffTrain: number, locale: LanguageCode) => {
  const texts: string[] = []
  const previous = trains[gotOffTrain]
  const next = trains[gotOffTrain + 1]

  const arrivalTime = addMinutes(previous.arrivalTime, arrivalDelay(previous)).getTime()
  const departureTime = addMinutes(next.departureTime, departureDelay(next)).getTime()

  // The delays put the connecting train's departure at or before our arrival
  const isMissedChange = arrivalTime >= departureTime
  const changeDurationInMinutes = isMissedChange ? 0 : millisecondsToMinutes(departureTime - arrivalTime)
  const isSafeChange = changeDurationInMinutes >= SAFE_DURATION_MINS

  if (isMissedChange) {
    texts.push(translate("notifications.exchange.missedChange", locale))
  } else if (!isSafeChange) {
    const unsafeChangeText = translate("notifications.exchange.unsafeChange", locale)
    texts.push(unsafeChangeText)
  }

  const platformKey = previous.destinationPlatform === next.originPlatform ? "stayOnPlatform" : "changePlatform"
  const platformText = translate(platformKey, locale, {
    scope: "notifications.exchange",
    platform: next.originPlatform,
  })
  texts.push(platformText)

  if (isMissedChange) return texts.join(" ")

  const waitTime = localizedDifference(arrivalTime, departureTime, locale)
  const waitTimeText = translate("notifications.exchange.waitTime", locale, { waitTime })
  texts.push(waitTimeText)

  return texts.join(" ")
}

/**
  @param filterPastNotifications If false, all notifications will be returned
  @param lastNotificationId If true, notifications with a greater id will be returned. Otherwise past notifications will be calculated by time + current delay
  @returns Filtered notification to send for ride
  */
export const buildNotifications = (
  route: RouteItem,
  ride: Ride,
  filterPastNotifications: boolean,
  lastNotificationId?: number,
): NotificationPayload[] => {
  const builtNotifications = [
    ...buildGetOnTrainNotifications(route, ride),
    ...buildNextStationNotifications(route, ride),
    ...buildGetOffTrainNotifications(route, ride),
  ]

  return builtNotifications
    .sort((a, b) => (a.time.isAfter(b.time) ? 1 : -1))
    .map((notification, index) => ({
      ...notification,
      id: index + 1,
    }))
    .filter((notification) => {
      if (!filterPastNotifications) {
        return true
      } else if (isNumber(lastNotificationId)) {
        return notification.id > lastNotificationId
      } else {
        return notificationDueAt(notification).isAfter(dayjs())
      }
    })
}

export const getUpdatedLastNotification = (route: RouteItem, ride: Ride, lastNotificationId: number) => {
  const notifications = buildNotifications(route, ride, false)
  return notifications.find((current) => current.id === lastNotificationId)
}
