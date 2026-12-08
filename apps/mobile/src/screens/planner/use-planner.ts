import { useState, useEffect } from "react"
import { AppState, Platform, Alert } from "react-native"
import type { AppStateStatus } from "react-native"
import { useShallow } from "zustand/react/shallow"
import HapticFeedback from "react-native-haptic-feedback"
import { useQuery } from "react-query"
import { differenceInHours, parseISO } from "date-fns"
import { useRouter, useIsFocused } from "expo-router"
import { useObserve } from "expo-observe"
import { useRoutePlanStore, useTrainRoutesStore, useDateTypeDisplayName, useSettingsStore } from "@/models"
import { useStations } from "@/data/stations"
import { translate, useFormattedDate } from "@/i18n"
import { save, load } from "@/utils/storage"
import { donateRouteIntent } from "@/utils/ios-helpers"
import { trackEvent } from "@/services/analytics"
import { useMountEffect } from "@/hooks"
import { routeListDayQueryKey } from "@/screens/route-list/route-list-query"
import { useStationSwap } from "./use-station-swap"

export type StationSlot = "origin" | "destination"

/** The planner's state and actions, shared by its classic and photo layouts */
export function usePlanner() {
  const router = useRouter()
  const { markInteractive } = useObserve()
  const { date, origin, destination, setDate, switchDirection } = useRoutePlanStore(
    useShallow((s) => ({
      date: s.date,
      origin: s.origin,
      destination: s.destination,
      setDate: s.setDate,
      switchDirection: s.switchDirection,
    })),
  )
  const dateTypeDisplayName = useDateTypeDisplayName()
  const isFocused = useIsFocused()
  const getRoutes = useTrainRoutesStore((s) => s.getRoutes)
  const [isDatePickerVisible, setDatePickerVisibility] = useState(false)

  const formattedDate = useFormattedDate(date)
  const isNow = formattedDate === translate("plan.now")
  // The photo layout moves whole panels across the screen, so it glides on a timed curve
  const plannerStyle = useSettingsStore((s) => s.plannerStyle)
  const stationSwap = useStationSwap({ motion: plannerStyle === "photos" ? "glide" : "spring" })
  const stations = useStations()

  const originData = origin ? stations.find((s) => s.id === origin.id) : undefined
  const destinationData = destination ? stations.find((s) => s.id === destination.id) : undefined

  const handleDateConfirm = (newDate: Date) => {
    // We have to hide the date picker before changing the date value:
    // https://github.com/react-native-datetimepicker/datetimepicker/issues/54#issuecomment-552951685
    setDatePickerVisibility(false)
    setDate(newDate)
  }

  const onDateReset = () => {
    trackEvent("reset_date_press")
    HapticFeedback.trigger("impactLight")
    setDate(new Date())
  }

  const onSwitchPress = () => {
    HapticFeedback.trigger("impactMedium")
    stationSwap.swap()
    switchDirection()
    trackEvent("switch_stations_btn_press")
  }

  const openStationPicker = (selectionType: StationSlot) => {
    router.push({ pathname: "/select-station", params: { selectionType } })
  }

  const canFindRoutes = !!origin && !!destination && origin.id !== destination.id

  const onGetRoutePress = () => {
    // Keeps React Compiler from reading the ids during render
    if (!origin || !destination) return
    const originId = origin.id
    const destinationId = destination.id
    if (Platform.OS === "ios") {
      donateRouteIntent(originId, destinationId)
    }
    router.push({
      pathname: "/route-list",
      params: { originId, destinationId, time: String(date.getTime()), enableQuery: "true" },
    })
  }

  const onDisabledFindPress = () => {
    if (origin && destination && origin.id === destination.id) {
      Alert.alert(translate("routes.sameStationsMessage"))
    }
  }

  /**
   * When the app is in the background it may remain active in memory.
   * Therefor, `routePlan.date` might be irrelevant when opening the app after a period of time.
   *
   * This effect refreshes the date if the app has been in the background for more than 1 hour.
   */
  useEffect(() => {
    function refreshDate(currentState: AppStateStatus) {
      if (currentState === "active") {
        load("lastAppLaunch").then((launchDate: string) => {
          if (launchDate) {
            const hoursDiff = differenceInHours(new Date(), parseISO(launchDate))

            if (hoursDiff >= 1) {
              setDate(new Date())
            }
          }
          save("lastAppLaunch", new Date())
        })
      }
    }

    save("lastAppLaunch", new Date())
    const subscription = AppState.addEventListener("change", refreshDate)

    return () => subscription.remove()
  }, [])

  useMountEffect(() => {
    // Mark the screen as interactive for EAS Observe TTI metrics.
    markInteractive()
  })

  // Prefetch the complete search result, including any automatic date change.
  const queryKey = routeListDayQueryKey(origin?.id, destination?.id, date.getTime())
  useQuery(queryKey, () => getRoutes(origin?.id, destination?.id, date.getTime()), {
    cacheTime: 7200000,
    retry: false,
    enabled: !!origin && !!destination && isFocused,
  })

  return {
    origin,
    destination,
    originData,
    destinationData,
    formattedDate,
    isNow,
    dateTypeDisplayName,
    isDatePickerVisible,
    openDatePicker: () => setDatePickerVisibility(true),
    closeDatePicker: () => setDatePickerVisibility(false),
    handleDateConfirm,
    onDateReset,
    stationSwap,
    onSwitchPress,
    openStationPicker,
    canFindRoutes,
    onGetRoutePress,
    onDisabledFindPress,
  }
}

export type Planner = ReturnType<typeof usePlanner>
