import { useEffect, useRef } from "react"
import { EmitterSubscription, Linking, NativeEventEmitter } from "react-native"
import { router, useNavigationContainerRef } from "expo-router"
import type { NavigationState } from "expo-router/react-navigation"
import { extractURLParams } from "@/utils/helpers/url"
import { donateRouteIntent, reloadAllTimelines } from "@/utils/ios-helpers"
import { useRoutePlanStore } from "@/models/route-plan/route-plan"
import { openActiveRide } from "@/utils/helpers/open-active-ride"
import { useRideStore } from "@/models/ride/ride"
import { useNavigationParamsStore } from "@/models/navigation-params/navigation-params"
import { isSameRoute } from "@/utils/helpers/ride-helpers"
import { trackEvent } from "@/services/analytics"
import { getWidgetFamilyFromURL } from "@/utils/widget-helpers"
import { getStationById } from "@/data/stations"
import { isWebsiteURL, parseWebsiteRouteURL } from "@/utils/helpers/web-links"
import { getInitialWebsiteHandoffURL } from "@/utils/website-handoff"
import { getShortcutRoute } from "@/utils/helpers/shortcut-helpers"
import Shortcuts, { ShortcutItem } from "react-native-quick-actions-shortcuts"
import * as Notifications from "expo-notifications"
import { findRecurringRideReminder } from "@/utils/recurring-ride-notifications"
import { timezoneCorrection } from "@/utils/helpers/date-helpers"

const ShortcutsEmitter = new NativeEventEmitter(Shortcuts)

/**
 * Handles navigation of deep links provided to the app.
 */
export function useDeepLinking(storeReady: boolean) {
  const pendingURL = useRef<string | null>(null)
  const navigationRef = useNavigationContainerRef()

  /**
   * Closes modals covering the main stack and the screens a previous deep link opened, so the next
   * deep-linked route list opens where the user was, without piling up on repeated widget taps.
   */
  function dismissDeepLinkedScreens() {
    // expo-router nests the app's layouts under its own root navigator.
    let parent = navigationRef.isReady() ? navigationRef.getRootState() : undefined
    while (parent && !parent.routes.some((route) => route.name === "(main)")) {
      parent = parent.routes[parent.index]?.state as NavigationState | undefined
    }
    if (!parent) return

    const mainIndex = parent.routes.findIndex((route) => route.name === "(main)")
    // Targeted, since the focused navigator is inside the modal. The queued dismiss and push then run on the main stack.
    if (parent.index > mainIndex) {
      navigationRef.dispatch({ type: "POP", payload: { count: parent.index - mainIndex }, target: parent.key })
    }

    const mainRoutes = parent.routes[mainIndex].state?.routes ?? []
    const deepLinkIndex = mainRoutes.findIndex((route) => (route.params as { deepLink?: string })?.deepLink === "true")
    if (deepLinkIndex !== -1) router.dismiss(mainRoutes.length - deepLinkIndex)
  }

  function deepLinkWidgetURL(url: string) {
    if (!storeReady) return

    const family = getWidgetFamilyFromURL(url)
    trackEvent("deep_link_widget", family ? { family } : undefined)

    const { originId, destinationId } = extractURLParams(url)
    const routePlan = useRoutePlanStore.getState()

    const origin = getStationById(originId)
    const destination = getStationById(destinationId)

    routePlan.setOrigin(origin)
    routePlan.setDestination(destination)

    dismissDeepLinkedScreens()
    router.push({
      pathname: "/route-list",
      params: {
        originId,
        destinationId,
        time: String(new Date().getTime()),
        enableQuery: "true",
        deepLink: "true",
      },
    })

    reloadAllTimelines()
    donateRouteIntent(originId, destinationId)
  }

  /** Whether the focused screen is the route details of the ride in progress, which already shows it live. */
  function isViewingRideRoute() {
    let state = navigationRef.isReady() ? (navigationRef.getRootState() as NavigationState | undefined) : undefined
    let focused: NavigationState["routes"][number] | undefined
    while (state) {
      focused = state.routes[state.index ?? state.routes.length - 1]
      state = focused?.state as NavigationState | undefined
    }
    if (focused?.name !== "route-details") return false
    // The route details screen shows the route in the params store.
    const { routeItem } = useNavigationParamsStore.getState()
    return !!routeItem && isSameRoute(useRideStore.getState().route, routeItem)
  }

  function deepLinkLiveActivity() {
    if (!storeReady) return
    trackEvent("deep_link_live_activity")
    if (isViewingRideRoute()) return
    openActiveRide()
  }

  function deepLinkWebsiteURL(url: string) {
    if (!storeReady) return

    const route = parseWebsiteRouteURL(url)
    trackEvent("deep_link_website", { page: route ? "routes" : "other" })
    if (!route) return

    const origin = getStationById(route.originId)
    const destination = getStationById(route.destinationId)
    if (!origin || !destination || origin.id === destination.id) return
    const viaStation = route.viaStationId ? getStationById(route.viaStationId) : undefined

    const routePlan = useRoutePlanStore.getState()
    routePlan.setOrigin(origin)
    routePlan.setDestination(destination)
    routePlan.setDate(new Date(route.time))
    // The website searches by departure time only.
    routePlan.setDateType("departure")

    dismissDeepLinkedScreens()
    router.push({
      pathname: "/route-list",
      params: {
        originId: origin.id,
        destinationId: destination.id,
        time: String(route.time),
        enableQuery: "true",
        deepLink: "true",
        ...(route.trip ? { trip: route.trip } : {}),
        ...(viaStation ? { viaStationId: viaStation.id } : {}),
      },
    })
  }

  function handleDeepLinkURL(url: string | null) {
    if (!url) return
    // Launch-time URL events (including Handoff) can arrive before persistence finishes.
    if (!storeReady) {
      pendingURL.current = url
      return
    }
    if (isWebsiteURL(url)) {
      deepLinkWebsiteURL(url)
      return
    }
    if (url.includes("widget")) {
      deepLinkWidgetURL(url)
    }
    if (url.toLowerCase().includes("liveactivity")) {
      deepLinkLiveActivity()
    }
  }

  /** A tapped recurring ride reminder: the route list at the ride's departure. */
  function openRecurringRideReminder(response: Notifications.NotificationResponse | null) {
    const reminder = findRecurringRideReminder(response?.notification.request)
    if (!reminder) return
    const origin = getStationById(String(reminder.originId))
    const destination = getStationById(String(reminder.destinationId))
    if (!origin || !destination) return
    trackEvent("recurring_ride_reminder_opened")
    // The reminder carries the real instant; the app reads schedule times as Israel's wall clock in the device's zone.
    const time = timezoneCorrection(new Date(reminder.departureAt)).getTime()

    const routePlan = useRoutePlanStore.getState()
    routePlan.setOrigin(origin)
    routePlan.setDestination(destination)
    routePlan.setDate(new Date(time))
    routePlan.setDateType("departure")

    dismissDeepLinkedScreens()
    router.push({
      pathname: "/route-list",
      params: {
        originId: origin.id,
        destinationId: destination.id,
        time: String(time),
        enableQuery: "true",
        deepLink: "true",
      },
    })
  }

  function openHomeScreenShortcut(item: ShortcutItem | null) {
    const route = getShortcutRoute(item)
    if (!route) return
    const origin = getStationById(route.originId)
    const destination = getStationById(route.destinationId)
    if (!origin || !destination) return

    const routePlan = useRoutePlanStore.getState()
    routePlan.setOrigin(origin)
    routePlan.setDestination(destination)
    routePlan.setDate(new Date())

    dismissDeepLinkedScreens()
    router.push({
      pathname: "/route-list",
      params: {
        originId: origin.id,
        destinationId: destination.id,
        time: String(new Date().getTime()),
        enableQuery: "true",
        deepLink: "true",
      },
    })
  }

  useEffect(() => {
    let linkingListener: EmitterSubscription
    let shortcutsListener: EmitterSubscription
    let active = true
    const queuedURL = pendingURL.current
    let receivedURL = !!queuedURL

    if (storeReady && queuedURL) {
      pendingURL.current = null
      handleDeepLinkURL(queuedURL)
    }

    Linking.getInitialURL().then((url) => {
      // Prefer the latest URL event to a stale launch URL, and ignore an old effect's result.
      if (active && !receivedURL) handleDeepLinkURL(url ?? getInitialWebsiteHandoffURL())
    })

    linkingListener = Linking.addEventListener("url", ({ url }) => {
      receivedURL = true
      handleDeepLinkURL(url)
    })

    let notificationListener: Notifications.Subscription | undefined
    if (storeReady) {
      Shortcuts.getInitialShortcut().then(openHomeScreenShortcut)
      shortcutsListener = ShortcutsEmitter.addListener("onShortcutItemPressed", openHomeScreenShortcut)

      // A reminder tapped while the app was closed, then any tapped later. Cleared once handled, so a later
      // render doesn't open it again.
      Notifications.getLastNotificationResponseAsync().then((response) => {
        if (!active || !findRecurringRideReminder(response?.notification.request)) return
        Notifications.clearLastNotificationResponseAsync()
        openRecurringRideReminder(response)
      })
      notificationListener = Notifications.addNotificationResponseReceivedListener((response) => {
        Notifications.clearLastNotificationResponseAsync()
        openRecurringRideReminder(response)
      })
    }

    return () => {
      active = false
      linkingListener?.remove()
      shortcutsListener?.remove()
      notificationListener?.remove()
    }
  }, [storeReady])
}
