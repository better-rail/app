import { create } from "zustand"
import { Platform } from "react-native"
import type AndroidHelpersModule from "@/utils/notification-helpers"
import iOSHelpers, { ActivityAuthorizationInfo } from "@/utils/ios-helpers"
import { RouteItem } from "@/services/api"
import { RideApi } from "@/services/api/ride-api"
import { RouteApi } from "@/services/api/route-api"
import { cancelArrivalAlarm } from "@/utils/arrival-alarm-native"
import { addStopRideListener, isLiveRideSupported, type NotificationPermissionState } from "@/modules/live-ride"
import { getRideRoute } from "@/utils/storage/background-storage"
import { head, last } from "lodash"
import { formatDateForAPI } from "@/utils/helpers/date-helpers"
import { addMinutes } from "date-fns"
import { translate } from "@/i18n"
import * as Sentry from "@sentry/react-native"
import { trackEvent } from "@/services/analytics"
import { showErrorAlert } from "@/utils/helpers/error-alert"
import { rideStartErrorLevel, rideStartErrorTags } from "@/utils/helpers/ride-errors"
import { isSameRoute } from "@/utils/helpers/ride-helpers"
import { refetchRideRoute } from "@/hooks/use-ride-progress/refetch-ride-route"
import type { ArrivalAlarmStop } from "@/utils/helpers/arrival-alarm-helpers"
import type { ArrivalAlarmSound } from "@/utils/arrival-alarm-sounds"

const routeApi = new RouteApi()

const reportRideStartFailure = (error: unknown, route: RouteItem) => {
  const tags = rideStartErrorTags(error)

  Sentry.withScope((scope) => {
    scope.setLevel(rideStartErrorLevel(error))
    scope.setTags({ feature: "live_ride", ...tags })
    scope.setContext("ride", {
      originId: head(route.trains)?.originStationId,
      destinationId: last(route.trains)?.destinationStationId,
      trains: route.trains.map((train) => train.trainNumber),
      departureDate: route.departureTimeString,
      delay: route.delay,
    })
    // Group these in Sentry by stage + reason. Without it they'd group by the axios message, which includes the URL.
    scope.setFingerprint(["live-ride-start-failed", tags.ride_start_stage, tags.ride_start_reason])
    Sentry.captureException(error)
  })

  trackEvent("start_live_ride_failed", tags)
}

// Loaded lazily to avoid a require cycle (notification-helpers imports back into the ride hooks/models).
// The Android helpers are only used at runtime on Android, so a deferred require is safe here.
const androidHelpers = () => (require("@/utils/notification-helpers") as { default: typeof AndroidHelpersModule }).default

const startRideHandler = (route: RouteItem): Promise<string> =>
  Platform.OS === "ios" ? iOSHelpers.startLiveActivity(route) : androidHelpers().startRideNotifications(route)

const endRideHandler = (routeId: string): Promise<boolean> =>
  Platform.OS === "ios" ? iOSHelpers.endLiveActivity(routeId) : androidHelpers().endRideNotifications(routeId)

export type ArrivalAlarm = {
  rideId: string
  alarmId: string
  leadMinutes: number
  /** One alarm for each stop the rider gets off: a transfer, the destination, or both */
  stops: ArrivalAlarmStop[]
  /** What it rings with. Missing on alarms set before the rider could choose, which ring with the system's. */
  sound?: ArrivalAlarmSound
}

export interface RideState {
  loading: boolean
  id: string | undefined
  route: RouteItem | undefined
  activityAuthorizationInfo: { areActivitiesEnabled: boolean; frequentPushesEnabled: boolean } | undefined
  notificationPermissionState: NotificationPermissionState | undefined
  rideCount: number
  canRunLiveActivities: boolean
  arrivalAlarm: ArrivalAlarm | undefined
  /** The stops the rider chose to ring before, by train. Undefined for the next stop. */
  arrivalAlarmStops: number[] | undefined
  /** The stops whose alarm already rang this ride, by train, so a changed alarm doesn't ring them again */
  arrivalAlarmRangStops: number[]
  /** A ride whose server-side alarm couldn't be removed yet, so it doesn't keep pushing moves */
  pendingArrivalAlarmRemoval: string | undefined
  /** Android: the rider was already asked to let the alarm take over the lock screen */
  arrivalAlarmFullScreenPrompted: boolean
}

export interface RideActions {
  setNotificationPermissionState: (newSettings: NotificationPermissionState) => void
  setActivityAuthorizationInfo: (newInfo: ActivityAuthorizationInfo) => void
  setCanRunLiveActivities: (value: boolean) => void
  checkLiveActivitiesSupported: () => Promise<boolean>
  checkLiveRideAuthorization: () => Promise<void>
  startRide: (route: RouteItem) => void
  stopRide: (rideId: string) => Promise<void>
  setRoute: (route: RouteItem | undefined) => void
  setRideLoading: (state: boolean) => void
  setRideId: (rideId: string | undefined) => void
  setRideCount: (count: number) => void
  isRideActive: (rideId: string) => void
  isRouteActive: (routeItem: RouteItem) => boolean
  originId: () => number | undefined
  destinationId: () => number | undefined
}

export type RideStore = RideState & RideActions

const initialRideState: RideState = {
  loading: false,
  id: undefined,
  route: undefined,
  activityAuthorizationInfo: undefined,
  notificationPermissionState: undefined,
  rideCount: 0,
  canRunLiveActivities: Platform.OS === "android" ? isLiveRideSupported() : false,
  arrivalAlarm: undefined,
  arrivalAlarmStops: undefined,
  arrivalAlarmRangStops: [],
  pendingArrivalAlarmRemoval: undefined,
  arrivalAlarmFullScreenPrompted: false,
}

export const resetRideStore = () => {
  const { id, arrivalAlarm } = useRideStore.getState()
  // Deleting all data mustn't leave an alarm that rings, or that the server keeps moving.
  if (arrivalAlarm) {
    cancelArrivalAlarm()
    if (id) new RideApi().removeRideAlarm(id)
  }

  useRideStore.setState(initialRideState)
}

export const useRideStore = create<RideStore>((set, get) => ({
  ...initialRideState,

  setNotificationPermissionState(newSettings) {
    set({ notificationPermissionState: newSettings })
  },

  setActivityAuthorizationInfo(newInfo) {
    set({ activityAuthorizationInfo: newInfo })
  },

  setCanRunLiveActivities(value) {
    set({ canRunLiveActivities: value })
  },

  async checkLiveActivitiesSupported() {
    if (Platform.OS === "ios") {
      const supported = await iOSHelpers.canRunLiveActivities()
      set({ canRunLiveActivities: supported })
      return supported
    }
    if (Platform.OS === "android") {
      const supported = isLiveRideSupported()
      set({ canRunLiveActivities: supported })
      return supported
    }
    set({ canRunLiveActivities: false })
    return false
  },

  async checkLiveRideAuthorization() {
    const { canRunLiveActivities } = get()
    if (!canRunLiveActivities) return

    if (Platform.OS === "ios") {
      const info = await iOSHelpers.activityAuthorizationInfo()
      if (info) set({ activityAuthorizationInfo: info })
    } else if (Platform.OS === "android") {
      const state = await androidHelpers().getPermissionState()
      set({ notificationPermissionState: state })
    }
  },

  startRide(route) {
    const { canRunLiveActivities } = get()
    if (!canRunLiveActivities) return

    set({ loading: true, route, arrivalAlarmStops: undefined, arrivalAlarmRangStops: [] })

    startRideHandler(route)
      .then((rideId) => {
        set((state) => ({ id: rideId, loading: false, rideCount: state.rideCount + 1 }))
      })
      .catch((error) => {
        set({ route: undefined, id: undefined, loading: false })

        if (Platform.OS === "android") {
          androidHelpers().cancelNotifications()
        }

        reportRideStartFailure(error, route)
        showErrorAlert({ title: translate("ride.error") })
      })
  },

  async stopRide(rideId) {
    const { canRunLiveActivities, id } = get()
    // Several signals can end the same ride; only the first one ends it
    if (!canRunLiveActivities || id !== rideId) return

    // The ride's alarm goes with it. Its server side is removed with the ride.
    if (get().arrivalAlarm) {
      cancelArrivalAlarm()
    }

    set({
      loading: true,
      id: undefined,
      route: undefined,
      arrivalAlarm: undefined,
      arrivalAlarmStops: undefined,
      arrivalAlarmRangStops: [],
      pendingArrivalAlarmRemoval: undefined,
    })

    await endRideHandler(rideId)
    set({ loading: false })
  },

  setRoute(route) {
    set({ route })
  },

  setRideLoading(state) {
    set({ loading: state })
  },

  setRideId(rideId) {
    set({ id: rideId })
  },

  setRideCount(count) {
    set({ rideCount: count })
  },

  async isRideActive(rideId) {
    const { canRunLiveActivities, route, id } = get()

    if (Platform.OS === "ios" && canRunLiveActivities) {
      iOSHelpers.isRideActive(rideId).then(async (tokens) => {
        if (tokens && tokens.length === 0) {
          await get().stopRide(rideId)
          // A recurring ride may have started by push while this one was over
          adoptAutoStartedRide().catch(() => {})
        }
      })
    } else if (Platform.OS === "android") {
      if (!route || !id) return

      const backgroundRoute = await getRideRoute().catch(() => null)
      if (!backgroundRoute) {
        get().stopRide(rideId)
        return
      }

      const originId = head(route.trains)?.originStationId
      const destinationId = last(route.trains)?.destinationStationId
      if (!originId || !destinationId) return

      const [date, time] = formatDateForAPI(route.departureTime)

      const options = { viaStation: route.viaStationId }
      routeApi
        .getRoutes(originId.toString(), destinationId.toString(), date, time, options)
        .then((routes) => {
          const currentRouteTrains = route.trains.map((train) => train.trainNumber).join()
          const currentRoute = routes.find((r) => currentRouteTrains === r.trains.map((train) => train.trainNumber).join())

          if (
            currentRoute &&
            Date.now() >= addMinutes(currentRoute.arrivalTime, last(currentRoute.trains)?.delay ?? 0).getTime()
          ) {
            get().stopRide(rideId)
          }
        })
        .catch((error) => console.error("Failed to check ride arrival", error))
    }
  },

  isRouteActive(routeItem) {
    return isSameRoute(get().route, routeItem)
  },

  originId() {
    const route = get().route
    if (!route) return undefined
    return route.trains[0].originStationId
  },

  destinationId() {
    const route = get().route
    if (!route) return undefined
    const lastTrainIndex = route.trains.length - 1
    return route.trains[lastTrainIndex].destinationStationId
  },
}))

// Exclude loading from persistence (transient state)
export function getRideSnapshot(state: RideState) {
  const { loading, ...rest } = state
  return rest
}

export function hydrateRideStore(data: any) {
  if (!data) return
  useRideStore.setState({
    loading: false,
    id: data.id ?? undefined,
    route: data.route ?? undefined,
    activityAuthorizationInfo: data.activityAuthorizationInfo ?? undefined,
    notificationPermissionState: data.notificationPermissionState ?? undefined,
    rideCount: data.rideCount ?? 0,
    canRunLiveActivities: Platform.OS === "android" ? isLiveRideSupported() : (data.canRunLiveActivities ?? false),
    arrivalAlarm: data.arrivalAlarm ?? undefined,
    arrivalAlarmStops: data.arrivalAlarmStops ?? undefined,
    arrivalAlarmRangStops: data.arrivalAlarmRangStops ?? [],
    pendingArrivalAlarmRemoval: data.pendingArrivalAlarmRemoval ?? undefined,
    arrivalAlarmFullScreenPrompted: data.arrivalAlarmFullScreenPrompted ?? false,
  })
}

let stopSubscription: (() => void) | undefined
let arrivalSubscription: (() => void) | undefined
let arrivalTimer: ReturnType<typeof setTimeout> | undefined

const ARRIVAL_RECHECK_MS = 60_000
// Without fresh data the ride still ends this long after arrival, like the server's overdue backstop
const ARRIVAL_OVERDUE_MINUTES = 30

const arrivalOf = (route: RouteItem) => addMinutes(route.arrivalTime, last(route.trains)?.delay ?? 0).getTime()

/** Checks for arrival while the app is open. Each route refresh re-arms it with the new delay. */
function armArrivalTimer({ id, route }: RideState) {
  clearTimeout(arrivalTimer)
  if (!id || !route) return

  arrivalTimer = setTimeout(() => confirmArrival(id, route), Math.max(arrivalOf(route) - Date.now(), 0))
}

/** The stored route goes stale away from route details, so the ride ends only once fresh delays agree it arrived. */
async function confirmArrival(id: string, route: RouteItem) {
  const fresh = await refetchRideRoute(routeApi, route).catch(() => undefined)
  const { id: currentId, route: currentRoute, setRoute, stopRide } = useRideStore.getState()
  // A newer route already re-armed the timer, or the ride is gone
  if (currentId !== id || currentRoute !== route) return

  if (fresh && arrivalOf(fresh) > Date.now()) {
    setRoute(fresh)
  } else if (fresh || Date.now() > addMinutes(arrivalOf(route), ARRIVAL_OVERDUE_MINUTES).getTime()) {
    stopRide(id)
  } else {
    arrivalTimer = setTimeout(() => confirmArrival(id, route), ARRIVAL_RECHECK_MS)
  }
}

/** Shows a ride started outside the app. Required lazily: auto-started-ride imports this store. */
const adoptAutoStartedRide = () =>
  (require("@/utils/auto-started-ride") as typeof import("@/utils/auto-started-ride")).adoptAutoStartedRide()

/**
 * Run afterCreate logic - checks if ride is still active and authorization.
 * Should be called after hydration.
 */
export function initializeRideStore() {
  const state = useRideStore.getState()
  if (state.id) {
    state.isRideActive(state.id)
  } else {
    adoptAutoStartedRide().catch(() => {})
  }
  state.checkLiveRideAuthorization().catch((error) => {
    Sentry.captureException(error, { tags: { feature: "live_ride", platform: Platform.OS } })
  })

  stopSubscription?.()
  stopSubscription = addStopRideListener(() => {
    const currentId = useRideStore.getState().id
    if (currentId) {
      useRideStore.getState().stopRide(currentId)
    }
  })

  arrivalSubscription?.()
  arrivalSubscription = useRideStore.subscribe((next, prev) => {
    if (next.id !== prev.id || next.route !== prev.route) armArrivalTimer(next)
  })
  armArrivalTimer(useRideStore.getState())
}
