import { Dayjs } from "dayjs"

export enum Status {
  getOff = "getOff",
  arrived = "arrived",
  inTransit = "inTransit",
  inExchange = "inExchange",
  waitForTrain = "waitForTrain",
}

export enum Provider {
  ios = "ios",
  android = "android",
}

export type BuildNotificationPayload = {
  time: Dayjs
  token: string
  provider: Provider
  shouldSendImmediately?: boolean
  /**
   * The delay at the station `time` is counted from, when it isn't `state.delay` (the delay the device counts down
   * with). Kept off `state`, which is pushed to the device as is.
   */
  scheduleDelay?: number
  state: {
    nextStationId: number
    delay: number
    status: Status
    /** The platform the next train leaves from, sent while the rider waits for it (waitForTrain, inExchange). */
    platform?: number
  }
  alert?: {
    title: string
    text: string
  }
}

export type NotificationPayload = BuildNotificationPayload & {
  id: number
}

export type ApnToken = {
  creationDate: Dayjs
  value: string
}
