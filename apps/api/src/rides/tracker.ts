/**
 * tracker.ts — one ride's notification schedule, driven by ticks.
 *
 * This is the Bun server's `Scheduler` with its two node-schedule jobs folded
 * into one `tick()`: the per-ride Durable Object (ride-do.ts) calls it from its
 * alarm once a minute in production (at the ride's own second, so the planner
 * work is spread across the minute, as before) and every 15 seconds for a test
 * ride. Each tick refreshes the route (delays) and rebuilds the notifications,
 * moves the device's arrival alarm when the delay changed, then sends whatever
 * is due — the exact decisions the two jobs made. Everything the next tick
 * needs survives an eviction through `state()`, which the Durable Object
 * persists after every change.
 */
import dayjs, { Dayjs } from "dayjs"
import { head, isEmpty, isNumber, max, omit } from "lodash"
import isSameOrBefore from "dayjs/plugin/isSameOrBefore"

dayjs.extend(isSameOrBefore)

import { logNames, Logger } from "../logs"
import { config } from "../config"
import { Ride, RideAlarmRequest } from "../types/ride"
import { RouteItem } from "../types/rail"
import { sendAlarmMovedNotification, sendNotification } from "./notify"
import { getRouteForRide } from "../requests"
import { RIDE_START_BUDGET } from "../requests/route-api"
import { NotificationPayload } from "../types/notification"
import { NotFoundRouteForRide, RideNotInTimeError } from "../utils/errors"
import { buildNotifications, getUpdatedLastNotification } from "../utils/ride-utils"
import { getAlarmFireDate, getAlarmMove } from "../utils/alarm-utils"
import { arrivalDelay } from "../utils/station-delay"
import { buildWaitForTrainNotiifcation, getNotificationToSend, notificationDueAt, rideUpdateSecond } from "../utils/notify-utils"

const PRODUCTION_TICK_MS = 60_000
const TEST_TICK_MS = 15_000
// The app starts a ride up to an hour before its train. A recurring ride starts itself on the server's schedule as
// early as that too (its longest lead time), to a train that may leave up to 5 minutes after the saved time, and
// iOS takes a moment to launch the app that registers it. The slack covers both.
const MAX_MINUTES_AHEAD = 75
// The last notification goes out at the arrival, so a ride still tracked this long after it is stuck.
const OVERDUE_MINUTES = 30
// Tries for a push worth resending (see `shouldResend`): the first send and up to two resends. Bounds how long one
// failing push can hold the ride up.
const MAX_SEND_ATTEMPTS = 3
// A resend doesn't wait for the next minute: an alert's moment is short (a get-on alert is due a minute before departure).
const RESEND_TICK_MS = 15_000
// An alert is resent until a minute after it was due. For a get-on alert that's the departure; the other alerts are
// followed by a notification a minute or two later, which a tick sends instead (it sends the latest due one) anyway.
const RESEND_WINDOW_MINUTES = 1

/**
 * Whether the train leaves too long from now to track the ride yet. Its delay doesn't count: a late train keeps a rider
 * who's already waiting for it, and refusing their ride would freeze their Live Activity with no updates.
 */
const isRideTooFarAhead = (route: Pick<RouteItem, "departureTime">, now: number) =>
  dayjs(route.departureTime).diff(now, "minutes") > MAX_MINUTES_AHEAD

/** A notification as stored: `time` is a Dayjs in memory and ISO text at rest. */
type StoredNotification = Omit<NotificationPayload, "time"> & { time: string }

export type TrackerState = {
  ride: Ride
  route: RouteItem
  lastSentNotification?: StoredNotification
  delayUpdatesStopped: boolean
  /** The queued notification whose push failed, and how many times it was tried. */
  failedSend?: FailedSend
}

type FailedSend = { id: number; attempts: number }

const store = (notification: NotificationPayload): StoredNotification => ({
  ...notification,
  time: notification.time.toISOString(),
})
const restore = (notification: StoredNotification): NotificationPayload => ({ ...notification, time: dayjs(notification.time) })

export class RideTracker {
  logger: Logger
  ride: Ride
  private route: RouteItem
  private lastSentNotification?: NotificationPayload
  private notificationsToSend: NotificationPayload[]
  // Mirrors the delay updater cancelling itself once nothing is left to send.
  private delayUpdatesStopped: boolean
  private failedSend?: FailedSend

  private constructor(ride: Ride, route: RouteItem, logger: Logger, previous?: TrackerState) {
    this.ride = ride
    this.route = route
    this.logger = logger
    this.lastSentNotification = previous?.lastSentNotification && restore(previous.lastSentNotification)
    this.delayUpdatesStopped = previous?.delayUpdatesStopped ?? false
    this.failedSend = previous?.failedSend
    this.notificationsToSend = this.buildRideNotifications(previous === undefined)
  }

  /** A new ride: the route is looked up and the ride has to be startable now (same rules as before). */
  static async create(ride: Ride, logger: Logger) {
    // The app waits on this one (POST /ride).
    const route = await getRouteForRide(ride, RIDE_START_BUDGET)
    if (!route) throw new NotFoundRouteForRide(logNames.routeApi.getRoutes.failed)

    if (
      config.env === "production" &&
      dayjs(route.arrivalTime)
        .add(arrivalDelay(route.trains[route.trains.length - 1]), "minutes")
        .isBefore(dayjs())
    ) {
      logger.info(logNames.scheduler.rideInPast, {
        date: ride.departureDate,
        origin: ride.originId,
        destination: ride.destinationId,
        trains: ride.trains,
      })
      throw new RideNotInTimeError(logNames.scheduler.rideInPast, "ride_in_past")
    }

    if (config.env === "production" && isRideTooFarAhead(route, Date.now())) {
      logger.info(logNames.scheduler.rideInFuture, {
        date: ride.departureDate,
        origin: ride.originId,
        destination: ride.destinationId,
        trains: ride.trains,
      })
      throw new RideNotInTimeError(logNames.scheduler.rideInFuture, "ride_in_future")
    }

    return new RideTracker(ride, route, logger)
  }

  /** A ride woken from storage: picks up exactly where the last tick left it. */
  static restore(state: TrackerState, logger: Logger) {
    return new RideTracker(state.ride, state.route, logger, state)
  }

  state(): TrackerState {
    return {
      ride: this.ride,
      route: this.route,
      lastSentNotification: this.lastSentNotification && store(this.lastSentNotification),
      delayUpdatesStopped: this.delayUpdatesStopped,
      failedSend: this.failedSend,
    }
  }

  /** The tick cadence, and when the next one is due. */
  nextTickAt(now: number): number {
    if (config.env !== "production") return now + TEST_TICK_MS
    if (this.isResendPending(now)) return now + RESEND_TICK_MS
    // Once a minute at this ride's own second (rideUpdateSecond), so the route
    // refreshes of all rides are spread across the minute.
    const second = rideUpdateSecond(this.ride.rideId)
    const minute = Math.floor(now / PRODUCTION_TICK_MS) * PRODUCTION_TICK_MS
    const candidate = minute + second * 1000
    return candidate > now ? candidate : candidate + PRODUCTION_TICK_MS
  }

  /** What `start()` did right away: tell the client its current state. */
  async startup() {
    if (config.env !== "production") return
    this.logger.info(logNames.scheduler.updateDelay.register, { second: rideUpdateSecond(this.ride.rideId) })
    const notification = this.lastSentNotification
    if (!notification || notification.id <= 0) return

    // A ride started right after a notification came due counts it as already sent, so this push is that
    // notification's only one. When it fails while still timely, it's put back in the queue for the ticks to resend.
    const result = await sendNotification({ ...notification, shouldSendImmediately: true }, this.route, this.logger)
    if (result === "transient" && notification.alert && this.isTimely(notification, new Date())) {
      this.lastSentNotification = getUpdatedLastNotification(this.route, this.ride, notification.id - 1)
      this.ride.lastNotificationId = this.lastSentNotification?.id ?? 0
      this.notificationsToSend = this.buildRideNotifications()
      this.failedSend = { id: notification.id, attempts: 1 }
      this.logger.warn(logNames.notifications.resend.scheduled, { notificationId: notification.id, attempts: 1 })
    }
  }

  /**
   * One tick: the delay update (every minute) followed by the notification job
   * (every minute in production, every 15 s for a test ride). Resolves with
   * whether the ride has ended — the last notification went out.
   */
  async tick(fireDate: Date): Promise<{ ended: boolean }> {
    if (config.env !== "production") {
      const notificationToSendNow = head(this.notificationsToSend)
      if (notificationToSendNow) return this.sendNotification(notificationToSendNow)
      return { ended: false }
    }

    // The backstop: whatever kept this ride from ending, the rider left the train long ago. Nothing is pushed,
    // and the Durable Object stops waking up every minute for good.
    if (this.isOverdue(fireDate)) {
      this.logger.warn(logNames.scheduler.rideOverdue, { lastNotificationId: this.ride.lastNotificationId })
      return { ended: true }
    }

    await this.updateDelay()

    // If there's a new notification to send, send it now
    const notificationToSendNow = getNotificationToSend(this.notificationsToSend, fireDate)
    if (notificationToSendNow) {
      // A resend past its moment still moves the Live Activity on, without the alert.
      const isLateResend = this.failedSend?.id === notificationToSendNow.id && !this.isTimely(notificationToSendNow, fireDate)
      return this.sendNotification(isLateResend ? omit(notificationToSendNow, ["alert"]) : notificationToSendNow)
    }

    // If there isn't new notification to send, update the delay of the current state
    if (this.lastSentNotification && this.lastSentNotification.id > 0) {
      const notificationWithUpdatedDelay = getUpdatedLastNotification(this.route, this.ride, this.lastSentNotification.id)
      return this.sendNotification(
        omit(notificationWithUpdatedDelay || this.lastSentNotification, ["alert", "shouldSendImmediately"]),
      )
    }

    // If the ride didn't depart yet, send wait for train notification
    const waitForTrainNotification = buildWaitForTrainNotiifcation(this.route, this.ride)
    const notificationTime = notificationDueAt(waitForTrainNotification)
    if (dayjs(fireDate).isSameOrBefore(notificationTime)) {
      return this.sendNotification(waitForTrainNotification)
    }

    // Nothing was sent and nothing is left to send, which no later tick can change.
    return { ended: isEmpty(this.notificationsToSend) }
  }

  private isOverdue(now: Date) {
    // The later of each train's delays, so a growing forecast never ends the ride before the rider arrives
    const delay = max(this.route.trains.flatMap((train) => [train.delay, arrivalDelay(train)])) ?? 0
    return dayjs(this.route.arrivalTime)
      .add(delay + OVERDUE_MINUTES, "minutes")
      .isBefore(now)
  }

  updateRideToken(token: string) {
    this.ride.token = token
    this.notificationsToSend = this.buildRideNotifications()
    return true
  }

  /** Saves the arrival alarm and returns when each stop should ring, or undefined when it couldn't be saved */
  setAlarm(request: RideAlarmRequest) {
    const stops = request.stops
      .filter((train) => this.route.trains[train])
      .map((train) => ({ train, fireDate: getAlarmFireDate(this.route, train, request.leadMinutes) }))
    if (stops.length === 0) return undefined

    this.ride.alarm = { ...request, stops }
    return stops
  }

  removeAlarm() {
    this.ride.alarm = undefined
    return true
  }

  /** Moves the device's arrival alarms when the delay changed. A failed push is retried on the next delay update. */
  private async syncAlarm() {
    const alarm = this.ride.alarm
    if (!alarm) return

    const stops = getAlarmMove(alarm, this.route, Date.now())
    if (!stops) return

    const sent = await sendAlarmMovedNotification(this.ride, alarm, this.route, stops, this.logger)
    // The rider changed or removed the alarm while the push was in flight.
    if (!sent || this.ride.alarm !== alarm) return

    this.ride.alarm = { ...alarm, stops }
  }

  /**
   * @param isInitialRun Should be true only on a fresh ride, used to get the initial
   *                     values for last send notification
   * @returns Filtered notifications to send
   */
  private buildRideNotifications(isInitialRun: boolean = false) {
    // Only a fresh ride finds its place by the clock. After that the place is the last notification's id, even
    // while none went out yet (id 0): a tick rebuilds this list right before it looks for what is due, and
    // filtering by the clock there would drop a notification the moment it comes due, before it is ever sent.
    const lastNotificationId = isInitialRun ? undefined : (this.lastSentNotification?.id ?? this.ride.lastNotificationId)
    const notifications = buildNotifications(this.route, this.ride, config.env === "production", lastNotificationId)

    if (config.env === "production") {
      // If it's the first run of this function, get the last sent notification
      if (isInitialRun && !isEmpty(notifications)) {
        const lastNotificationId = notifications[0].id - 1
        const notification = getUpdatedLastNotification(this.route, this.ride, lastNotificationId)
        this.updateLastNotification(notification)
      }

      return notifications
    } else {
      // Test ride, build notifications with 15 seconds gap. Unfiltered by `buildNotifications`, so the ones already
      // sent are dropped here: a rebuild (a restore, a new token) otherwise restarts the queue at a notification
      // the send guard refuses, and the ride stalls.
      let lastDate = dayjs()
      const unsent = isNumber(lastNotificationId)
        ? notifications.filter((notification) => notification.id > lastNotificationId)
        : notifications
      return unsent.map((notification) => {
        lastDate = lastDate.add(15, "seconds")

        return {
          ...notification,
          time: lastDate,
          state: {
            ...notification.state,
            delay: 0,
          },
        }
      })
    }
  }

  /**
   * The delay updater: every minute, refresh the route and rebuild
   * `notificationsToSend` with updated delays, removing past notifications.
   */
  private async updateDelay() {
    if (this.delayUpdatesStopped) return
    if (isEmpty(this.notificationsToSend)) {
      this.delayUpdatesStopped = true
      this.logger.info(logNames.scheduler.updateDelay.cancel)
      return
    }

    const newRoute = await getRouteForRide(this.ride)
    if (!newRoute) return

    this.route = newRoute
    this.notificationsToSend = this.buildRideNotifications()
    await this.syncAlarm()

    if (!isEmpty(this.notificationsToSend)) {
      this.logger.info(logNames.scheduler.updateDelay.updated, {
        delay: this.notificationsToSend[0].state.delay,
      })
    }
  }

  /**
   * - Checks if the notification wasn't sent yet
   * - Sends it, and leaves it queued for the next tick when the push failed and is worth resending
   * - Removes it from `this.notificationsToSend`
   * - Updates last sent notification
   * - Ends the ride if the ride has ended
   */
  private async sendNotification(notification: NotificationPayload): Promise<{ ended: boolean }> {
    if (!this.lastSentNotification || notification.id >= this.lastSentNotification.id) {
      const result = await sendNotification(notification, this.route, this.logger)

      if (result === "transient" && this.shouldResend(notification)) {
        const attempts = (this.failedSend?.id === notification.id ? this.failedSend.attempts : 0) + 1
        if (attempts < MAX_SEND_ATTEMPTS) {
          // Left queued, and the last sent notification stays put, so the next tick (in RESEND_TICK_MS) rebuilds it and
          // sends it again, alert and all, while it's timely (`isTimely`). Once a later notification comes due, a tick
          // sends that one instead and this one is dropped with the rest before it.
          this.failedSend = { id: notification.id, attempts }
          this.logger.warn(logNames.notifications.resend.scheduled, { notificationId: notification.id, attempts })
          return { ended: false }
        }
        this.logger.warn(logNames.notifications.resend.gaveUp, { notificationId: notification.id, attempts })
      }
      // A refresh of the current state (an older id) in between leaves the count, so a forecast that moves the failed
      // notification's time back and forth can't buy it more tries.
      if (this.failedSend && notification.id >= this.failedSend.id) this.failedSend = undefined

      this.notificationsToSend = this.notificationsToSend.filter((notificationToSend) => notificationToSend.id > notification.id)
      if (isEmpty(this.notificationsToSend)) {
        return { ended: true }
      }
      this.updateLastNotification(notification)
    }
    return { ended: false }
  }

  /**
   * Whether a failed push should be sent again on the next tick: a queued notification with an alert, which no later
   * push repeats (a state update without one is superseded by the next tick's fresh state anyway), or the last one,
   * which ends the Live Activity and after which no tick runs.
   *
   * A resend can show an iOS alert twice when the "failed" push did reach the phone (a network error after APNs took
   * it). That takes a failure after delivery, so it's rare; Android's alert has a stable id and replaces itself.
   */
  private shouldResend(notification: NotificationPayload) {
    const queued = this.notificationsToSend.some((queuedNotification) => queuedNotification.id === notification.id)
    if (!queued) return false
    const isLast = notification.id === this.notificationsToSend[this.notificationsToSend.length - 1].id
    return Boolean(notification.alert) || isLast
  }

  /** Whether an alert is still worth resending at `now`: up to RESEND_WINDOW_MINUTES after it was due. */
  private isTimely(notification: NotificationPayload, now: Date) {
    return !dayjs(now).isAfter(notificationDueAt(notification).add(RESEND_WINDOW_MINUTES, "minutes"))
  }

  /** Whether the failed notification is due and a resend of it would still go out with what it failed to deliver. */
  private isResendPending(now: number) {
    const failedSend = this.failedSend
    const notification = failedSend && this.notificationsToSend.find((queued) => queued.id === failedSend.id)
    if (!notification || notificationDueAt(notification).isAfter(now)) return false
    // The last notification has no alert to go stale: it's resent until the cap ends the ride.
    return !notification.alert || this.isTimely(notification, new Date(now))
  }

  /** Updates `this.lastSentNotification` and the ride's last notification id, which keeps the ride alive across evictions */
  private updateLastNotification(notification?: NotificationPayload) {
    if (notification) {
      this.lastSentNotification = notification
    }

    this.ride.lastNotificationId = notification?.id || 0
  }
}

export type { Dayjs }
