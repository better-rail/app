import dayjs from "dayjs"
import { flatMap, flatten, last, compact, chain } from "lodash"

import { Ride } from "../types/ride"
import { RouteItem } from "../types/rail"
import { translate } from "../locales/i18n"
import { isLastTrain, exchangeTrainPrompt, isFirstTrain } from "./ride-utils"
import { BuildNotificationPayload, NotificationPayload, Status } from "../types/notification"
import { arrivalDelay, departureDelay, stationDelay } from "./station-delay"

export const rideUpdateSecond = (rideId: string) => {
  let hashValue = 0

  for (let i = 0; i < rideId.length; i++) {
    hashValue += rideId.charCodeAt(i)
  }

  return hashValue % 60
}

/** When a notification is due: its time, delayed by the forecast at the station that time is counted from. */
export const notificationDueAt = (notification: BuildNotificationPayload) =>
  notification.time.add(notification.scheduleDelay ?? notification.state.delay, "minutes")

export const getNotificationToSend = (notifications: NotificationPayload[], date: Date) => {
  return chain(notifications)
    .filter((notification) => notificationDueAt(notification).isSameOrBefore(date))
    .sort((a, b) => (a.time.isAfter(b.time) ? 1 : -1))
    .last()
    .value()
}

/** A platform is 0 when the schedule missed it, so it's left out rather than replacing the one the client saved. */
const knownPlatform = (platform?: number) => (platform && platform > 0 ? platform : undefined)

export const buildWaitForTrainNotiifcation = (route: RouteItem, ride: Ride): NotificationPayload => {
  const train = route.trains[0]

  return {
    id: 0,
    token: ride.token,
    provider: ride.provider,
    shouldSendImmediately: false,
    time: dayjs(train.departureTime).subtract(2, "minute"),
    state: {
      delay: departureDelay(train),
      status: Status.waitForTrain,
      nextStationId: train.originStationId,
      platform: knownPlatform(train.originPlatform),
    },
  }
}

export const buildGetOnTrainNotifications = (route: RouteItem, ride: Ride): BuildNotificationPayload[] => {
  return route.trains.map((train) => ({
    token: ride.token,
    provider: ride.provider,
    shouldSendImmediately: true,
    time: dayjs(train.departureTime).subtract(1, "minute"),
    state: {
      delay: departureDelay(train),
      status: isFirstTrain(route.trains, train) ? Status.waitForTrain : Status.inExchange,
      nextStationId: train.originStationId,
      platform: knownPlatform(train.originPlatform),
    },
    alert: {
      title: translate("notifications.getOn.title", ride.locale),
      text: translate("notifications.getOn.description", ride.locale, {
        lastStop: train.lastStop,
        platform: train.originPlatform,
      }),
    },
  }))
}

export const buildNextStationNotifications = (route: RouteItem, ride: Ride): BuildNotificationPayload[] => {
  return flatMap(route.trains, (train) => {
    const lastStationNotificationTime = dayjs(last(train.stopStations)?.departureTime || train.departureTime).add(1, "minutes")
    const shouldSendLastStationNotification = lastStationNotificationTime.isBefore(
      dayjs(train.arrivalTime).subtract(3, "minutes"),
    )

    const lastStation = shouldSendLastStationNotification && {
      token: ride.token,
      provider: ride.provider,
      shouldSendImmediately: true,
      time: lastStationNotificationTime,
      scheduleDelay: last(train.stopStations) ? stationDelay(train, last(train.stopStations)!.stationId) : departureDelay(train),
      state: {
        delay: arrivalDelay(train),
        status: Status.inTransit,
        nextStationId: train.destinationStationId,
      },
    }

    const passthroughStations = train.stopStations.map((station, index) => ({
      token: ride.token,
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(index === 0 ? train.departureTime : train.stopStations[index - 1].departureTime).add(1, "minute"),
      scheduleDelay: index === 0 ? departureDelay(train) : stationDelay(train, train.stopStations[index - 1].stationId),
      state: {
        delay: arrivalDelay(train),
        status: Status.inTransit,
        nextStationId: station.stationId,
      },
    }))

    return compact([...passthroughStations, lastStation])
  })
}

export const buildGetOffTrainNotifications = (route: RouteItem, ride: Ride): BuildNotificationPayload[] => {
  return flatten(
    route.trains.map((train, index) => {
      return compact([
        {
          token: ride.token,
          provider: ride.provider,
          shouldSendImmediately: false,
          time: dayjs(train.arrivalTime).subtract(3, "minutes"),
          state: {
            delay: arrivalDelay(train),
            status: Status.inTransit,
            nextStationId: train.destinationStationId,
          },
          alert: {
            title: translate("notifications.prepareToGetOff.title", ride.locale),
            text: translate("notifications.prepareToGetOff.description", ride.locale, {
              station: train.destinationStationName,
            }),
          },
        },
        {
          token: ride.token,
          provider: ride.provider,
          shouldSendImmediately: true,
          time: dayjs(train.arrivalTime).subtract(1, "minutes"),
          state: {
            delay: arrivalDelay(train),
            status: Status.getOff,
            nextStationId: train.destinationStationId,
          },
          alert: {
            title: translate("notifications.getOff.title", ride.locale),
            text: isLastTrain(route.trains, train)
              ? translate("notifications.getOff.description", ride.locale, {
                  station: train.destinationStationName,
                })
              : exchangeTrainPrompt(route.trains, index, ride.locale),
          },
        },
        {
          token: ride.token,
          provider: ride.provider,
          shouldSendImmediately: true,
          time: dayjs(train.arrivalTime),
          scheduleDelay: arrivalDelay(train),
          state: {
            nextStationId: train.destinationStationId,
            status: isLastTrain(route.trains, train) ? Status.arrived : Status.inExchange,
            // At a change the device counts down to the next train's departure
            delay: isLastTrain(route.trains, train) ? arrivalDelay(train) : departureDelay(route.trains[index + 1]),
            platform: knownPlatform(route.trains[index + 1]?.originPlatform),
          },
        },
        !isLastTrain(route.trains, train) && {
          token: ride.token,
          provider: ride.provider,
          shouldSendImmediately: true,
          time: dayjs(train.arrivalTime).add(1, "minutes"),
          scheduleDelay: arrivalDelay(train),
          state: {
            nextStationId: train.destinationStationId,
            status: Status.inExchange,
            delay: departureDelay(route.trains[index + 1]),
            platform: knownPlatform(route.trains[index + 1].originPlatform),
          },
        },
      ])
    }),
  )
}
