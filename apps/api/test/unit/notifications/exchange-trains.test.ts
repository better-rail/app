import dayjs from "dayjs"

import { minutesInMs } from "../helpers/utils"
import { Status } from "../../../src/types/notification"
import { exchangeTrainPrompt } from "../../../src/utils/ride-utils"
import { exchangeRoute, now, exchangeDuration, ride, getOffInExchangeTime, unsafeChangeTrains, missedChangeTrains } from "./mocks"
import {
  buildGetOnTrainNotifications,
  buildNextStationNotifications,
  buildGetOffTrainNotifications,
} from "../../../src/utils/notify-utils"

test("build get on notification for exchange train", () => {
  const getOnNotifications = buildGetOnTrainNotifications(exchangeRoute, ride)

  expect(getOnNotifications).toMatchObject([
    {
      token: ride.token,
      state: {
        delay: 2,
        nextStationId: 10,
        status: Status.waitForTrain,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now - minutesInMs(1)),
      alert: {
        title: "Hop on board!",
        text: "Take the train from Platform 6 to Ashkelon.",
      },
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 30,
        status: Status.inExchange,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now + minutesInMs(14)),
      alert: {
        title: "Hop on board!",
        text: "Take the train from Platform 4 to Jerusalem - Yitzhak Navon.",
      },
    },
  ])
})

test("build next station notifications for exchange train", () => {
  const nextStationNotifications = buildNextStationNotifications(exchangeRoute, ride)

  expect(nextStationNotifications).toMatchObject([
    {
      token: ride.token,
      state: {
        delay: 2,
        nextStationId: 20,
        status: Status.inTransit,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now + minutesInMs(1)),
    },
    {
      token: ride.token,
      state: {
        delay: 2,
        nextStationId: 30,
        status: Status.inTransit,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now + minutesInMs(6)),
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 50,
        status: Status.inTransit,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now + minutesInMs(16)),
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 60,
        status: Status.inTransit,
      },
      shouldSendImmediately: true,
      provider: ride.provider,
      time: dayjs(now + minutesInMs(21)),
    },
  ])
})

test("build get off notifications for exchange train", () => {
  const getOffNotifications = buildGetOffTrainNotifications(exchangeRoute, ride)

  expect(getOffNotifications).toMatchObject([
    {
      token: ride.token,
      state: {
        delay: 2,
        nextStationId: 30,
        status: Status.inTransit,
      },
      provider: ride.provider,
      shouldSendImmediately: false,
      time: dayjs(now + getOffInExchangeTime - minutesInMs(3)),
      alert: {
        title: "Prepare to exit the train",
        text: "The train arriving soon at Tel Aviv - Savidor Center.",
      },
    },
    {
      token: ride.token,
      state: {
        delay: 2,
        nextStationId: 30,
        status: Status.getOff,
      },
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(now + getOffInExchangeTime - minutesInMs(1)),
      alert: {
        title: "Time to get off!",
        text: "Change to Platform 4. Wait 7 minutes for your next train.",
      },
    },
    {
      token: ride.token,
      // Arriving at the change, the device counts down to the next train's departure (its delay, 4)
      state: {
        delay: 4,
        nextStationId: 30,
        status: Status.inExchange,
      },
      scheduleDelay: 2,
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(now + getOffInExchangeTime),
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 30,
        status: Status.inExchange,
      },
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(now + getOffInExchangeTime + minutesInMs(1)),
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 60,
        status: Status.inTransit,
      },
      provider: ride.provider,
      shouldSendImmediately: false,
      time: dayjs(now + exchangeDuration - minutesInMs(3)),
      alert: {
        title: "Prepare to exit the train",
        text: "The train arriving soon at Jerusalem - Yitzhak Navon.",
      },
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 60,
        status: Status.getOff,
      },
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(now + exchangeDuration - minutesInMs(1)),
      alert: {
        title: "Time to get off!",
        text: "The train arrives at Jerusalem - Yitzhak Navon. Get ready to exit!",
      },
    },
    {
      token: ride.token,
      state: {
        delay: 4,
        nextStationId: 60,
        status: Status.arrived,
      },
      provider: ride.provider,
      shouldSendImmediately: true,
      time: dayjs(now + exchangeDuration),
    },
  ])
})

test("sends the platform of the train the rider waits for", () => {
  // The Live Activity's route is fixed at ride start, so a platform changed since only reaches it through these states.
  expect(buildGetOnTrainNotifications(exchangeRoute, ride).map((n) => n.state.platform)).toEqual([6, 4])
  expect(buildGetOffTrainNotifications(exchangeRoute, ride).map((n) => n.state.platform)).toEqual([
    undefined,
    undefined,
    4,
    4,
    undefined,
    undefined,
    undefined,
  ])
})

test("build exchange notification for unsafe change", () => {
  const exchangeTrainText = exchangeTrainPrompt(unsafeChangeTrains, 0, ride.locale)

  expect(exchangeTrainText).toBe("This change isn't guaranteed. Change to Platform 4. Wait 1 minute for your next train.")
})

test("build exchange notification for a change the delays make impossible", () => {
  const exchangeTrainText = exchangeTrainPrompt(missedChangeTrains, 0, ride.locale)

  expect(exchangeTrainText).toBe(
    "With current delays, you may miss the next train. It sometimes waits for a late train. Stay on Platform 3.",
  )
})
