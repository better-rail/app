import { useRef, useEffect } from "react"
import { Image, ImageBackground, Platform, View, Animated as RNAnimated, Pressable } from "react-native"
import { openDelayGuardSheet } from "@/utils/helpers/delay-guard-helpers"
import type { ViewStyle } from "react-native"
import Animated, { SharedTransitionBoundary } from "react-native-reanimated"
import { StyleSheet } from "react-native-unistyles"
import { useRouter, useNavigation, useIsFocused, Stack } from "expo-router"
import { trackEvent } from "@/services/analytics"
import { useSafeAreaInsets } from "react-native-safe-area-context"
import LinearGradient from "react-native-linear-gradient"
import { color, spacing } from "@/theme"
import { StarIcon } from "@/components/star-icon/star-icon"
import { IS_E2E } from "@/config/e2e"
import HapticFeedback from "react-native-haptic-feedback"
import { stationsObject, stationLocale } from "@/data/stations"
import { translate } from "@/i18n"
import { useShallow } from "zustand/react/shallow"
import { useFavoritesStore, useRoutePlanStore, useSettingsStore, activeFilterCount } from "@/models"
import * as Burnt from "burnt"
import type { RouteItem } from "@/services/api"
import { ContextMenu } from "@/components/context-menu/context-menu"
import { addRouteToCalendar as addRouteToCalendarHelper, CalendarEventConfig } from "@/utils/helpers/calendar-helpers"
import { createContextMenuActions } from "@/components/route-card/route-context-menu-actions"
import { GlassView } from "expo-glass-effect"
import { isLiquidGlassSupported, useGlassTint } from "@/utils/liquid-glass"
import { HeaderBackButton } from "@/components/header-back-button"
import { RouteStationNameButton } from "./route-station-name-button"
import { format } from "date-fns"
import { findRecurringRide, useRecurringRidesStore } from "@/models/recurring-rides/recurring-rides"

const arrowIcon = require("../../../assets/arrow-left.png")
const ellipsisIcon = require("../../../assets/ellipsis.regular.png")

/** A plain Image, not `MenuIcon`: a Touchable child would swallow the menu's tap. */
function HeaderMenuIcon({ active }: { active?: boolean }) {
  return (
    <Image
      source={ellipsisIcon}
      accessible
      accessibilityRole="button"
      accessibilityLabel={translate("routes.routeActions")}
      style={[styles.headerMenuIcon, active && styles.headerMenuIconActive]}
    />
  )
}

export interface RouteDetailsHeaderProps {
  originId: string
  destinationId: string
  routeItem?: RouteItem
  /**
   * The screen name we're displaying the header inside
   */
  screenName?: "routeList" | "routeDetails" | "activeRide"
  style?: ViewStyle
  eventConfig?: CalendarEventConfig
  showEntireRoute?: boolean
  setShowEntireRoute?: React.Dispatch<React.SetStateAction<boolean>>
}

export function RouteDetailsHeader(props: RouteDetailsHeaderProps) {
  const glassTint = useGlassTint("secondary")
  const { routeItem, originId, destinationId, screenName, style, showEntireRoute, setShowEntireRoute } = props
  const {
    routes: favoriteRoutesData,
    add: addFavorite,
    remove: removeFavorite,
  } = useFavoritesStore(useShallow((s) => ({ routes: s.routes, add: s.add, remove: s.remove })))
  const {
    origin: routePlanOrigin,
    destination: routePlanDestination,
    switchDirection,
  } = useRoutePlanStore(useShallow((s) => ({ origin: s.origin, destination: s.destination, switchDirection: s.switchDirection })))
  const filterCount = useSettingsStore(activeFilterCount)
  const isFilterActive = filterCount > 0
  const router = useRouter()
  const navigation = useNavigation()
  const isFocused = useIsFocused()
  const insets = useSafeAreaInsets()
  const routeEditDisabled = screenName !== "routeList"

  const stationCardScale = useRef(new RNAnimated.Value(1)).current

  // A station can outlive its entry in `stations.ts` — it may still sit in a favorite route, a
  // recent search or a deep link. Reading it blindly throws and takes the whole screen down.
  const originStation = stationsObject[originId]
  const destinationStation = stationsObject[destinationId]
  const originName = originStation?.[stationLocale]
  const destinationName = destinationStation?.[stationLocale]
  const routeId = `${originId}${destinationId}`
  const isFavorite = favoriteRoutesData.some((fav) => fav.id === routeId)
  // A native header lets UIKit place the buttons, e.g. in the iPhone Duo's sidebar when unfolded.
  const useNativeToolbar = (screenName === "routeList" || screenName === "routeDetails") && Platform.OS === "ios"
  // The route list and route details share these tags, so the header holds still while the screens slide.
  // On iOS only the stations are shared: Reanimated draws a moving view above the native header, so a shared photo
  // would hide the header buttons. Android draws its buttons itself, so they are shared along with the photo.
  const sharedTagPrefix =
    screenName === "routeList" || screenName === "routeDetails" ? `route-header-${originId}-${destinationId}` : undefined
  const sharesWholeHeader = sharedTagPrefix && Platform.OS === "android"
  const sharedTag = (part: string, shared = sharesWholeHeader) => (shared ? `${sharedTagPrefix}-${part}` : undefined)

  const scaleStationCards = () => {
    RNAnimated.sequence([
      RNAnimated.timing(stationCardScale, {
        toValue: 0.94,
        duration: 175,
        useNativeDriver: true,
      }),
      RNAnimated.timing(stationCardScale, {
        toValue: 1,
        duration: 175,
        useNativeDriver: true,
      }),
    ]).start()
  }

  const swapDirection = () => {
    scaleStationCards()
    HapticFeedback.trigger("impactMedium")
    setTimeout(() => {
      switchDirection()
    }, 50)
  }

  const changeOriginStation = () => {
    router.push({ pathname: "/select-station", params: { selectionType: "origin" } })
  }

  const changeDestinationStation = () => {
    router.push({ pathname: "/select-station", params: { selectionType: "destination" } })
  }

  const addToCalendar = async () => {
    if (!routeItem) return

    try {
      await addRouteToCalendarHelper(routeItem)
    } catch (error) {
      // Error handling is already done in the helper
      console.error("Failed to add to calendar:", error)
    }
  }

  const viaStationId = routeItem?.viaStationId ? Number(routeItem.viaStationId) : undefined
  const hasRecurringRide = useRecurringRidesStore(
    (state) =>
      !!routeItem &&
      !!findRecurringRide(
        state.rides,
        {
          originId: Number(originId),
          destinationId: Number(destinationId),
          viaStationId,
          departureTime: format(routeItem.departureTime, "HH:mm"),
        },
        format(routeItem.departureTime, "yyyy-MM-dd"),
      ),
  )

  const openRecurringRideSheet = () => {
    if (!routeItem) return
    trackEvent("recurring_ride_sheet_opened")
    router.push({
      pathname: "/recurring-ride",
      params: {
        originId,
        destinationId,
        ...(viaStationId && { viaStationId: String(viaStationId) }),
        departureAt: String(routeItem.departureTime),
      },
    })
  }

  const openFaresSheet = () => {
    HapticFeedback.trigger("impactMedium")
    router.push({ pathname: "/fares", params: { originId, destinationId } })
  }

  const handleFavoritePress = () => {
    const favorite = { id: routeId, originId, destinationId }
    if (!isFavorite) {
      if (!IS_E2E) Burnt.alert({ title: translate("favorites.added"), duration: 1.5 })
      HapticFeedback.trigger("impactMedium")
      addFavorite(favorite)
      trackEvent("favorite_route_added")
    } else {
      HapticFeedback.trigger("impactLight")
      removeFavorite(favorite.id)
      trackEvent("favorite_route_removed")
    }
  }

  const openFilterSheet = () => {
    HapticFeedback.trigger("impactMedium")
    router.push("/filter")
  }

  // The trip's two stations, each opening its card (status, next trains, entrances and hours).
  const stationActions = [
    { id: originId, title: translate("routes.aboutOrigin") },
    { id: destinationId, title: translate("routes.aboutDestination") },
  ]
    .filter((station) => station.id)
    .map((station) => ({
      title: station.title,
      systemIcon: "info.circle" as const,
      onPress: () => {
        trackEvent("route_station_info_opened", { stationId: String(station.id), source: screenName ?? "routeList" })
        router.push({ pathname: "/station", params: { stationId: String(station.id) } })
      },
    }))

  const routeMenuActions = (() => {
    if (!routeItem) return []
    return createContextMenuActions(routeItem, originId, destinationId)
  })()

  const shareAction = routeMenuActions.find((action) => action.systemIcon === "square.and.arrow.up")

  const handleShare = async () => {
    if (shareAction) {
      await shareAction.onPress()
    }
  }

  // Only the route list reads its stations from params — the other screens use the params store.
  useEffect(() => {
    if (routeEditDisabled) return

    const nextOriginId = routePlanOrigin?.id
    const nextDestinationId = routePlanDestination?.id
    if (!nextOriginId || !nextDestinationId) return
    if (nextOriginId === originId && nextDestinationId === destinationId) return

    navigation.setParams({ originId: nextOriginId, destinationId: nextDestinationId } as never)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [routePlanOrigin?.id, routePlanDestination?.id, originId, destinationId, routeEditDisabled])

  // Literal icon names so the native header menu accepts them as SF Symbols.
  const routeDetailsActions = [
    {
      title: translate("routes.share"),
      systemIcon: "square.and.arrow.up" as const,
      onPress: handleShare,
    },
    {
      title: translate("routeDetails.addToCalendar"),
      systemIcon: "calendar" as const,
      onPress: addToCalendar,
    },
    {
      title: translate(showEntireRoute ? "routeDetails.hideAllStations" : "routeDetails.showAllStations"),
      systemIcon: showEntireRoute ? ("rectangle.compress.vertical" as const) : ("rectangle.expand.vertical" as const),
      onPress: () => setShowEntireRoute((prev) => !prev),
    },
    {
      title: translate("fares.title"),
      systemIcon: "shekelsign.circle" as const,
      onPress: openFaresSheet,
    },
    {
      title: translate(hasRecurringRide ? "recurringRides.menuEdit" : "recurringRides.menuAction"),
      systemIcon: "repeat" as const,
      onPress: openRecurringRideSheet,
    },
    {
      title: translate("delayGuard.title"),
      systemIcon: "bell.badge" as const,
      onPress: () => routeItem && openDelayGuardSheet(routeItem, "route_details"),
    },
    ...stationActions,
  ]

  const renderHeaderRight = () => {
    if (screenName === "routeDetails") {
      return (
        <Animated.View sharedTransitionTag={sharedTag("menu")}>
          <ContextMenu mode="tap" actions={routeDetailsActions}>
            <HeaderMenuIcon />
          </ContextMenu>
        </Animated.View>
      )
    }

    // Mirrors the native iOS toolbar: fares and filter sit behind one ellipsis menu.
    const routeListActions = [
      {
        title: translate("fares.title"),
        systemIcon: "shekelsign.circle",
        onPress: openFaresSheet,
      },
      {
        title: isFilterActive ? `${translate("routes.filter")} (${filterCount})` : translate("routes.filter"),
        systemIcon: "line.3.horizontal.decrease",
        selected: isFilterActive,
        onPress: openFilterSheet,
      },
      ...stationActions,
    ]

    return (
      <>
        <StarIcon style={{ marginEnd: -spacing[3] }} filled={isFavorite} onPress={handleFavoritePress} />
        {/* Only the menu is on both screens, so the star isn't shared. */}
        <Animated.View sharedTransitionTag={sharedTag("menu")} style={{ marginLeft: spacing[3] }}>
          <ContextMenu mode="tap" actions={routeListActions}>
            <HeaderMenuIcon active={isFilterActive} />
          </ContextMenu>
        </Animated.View>
      </>
    )
  }

  return (
    // Reanimated pairs shared views only between the screens' active boundaries.
    <SharedTransitionBoundary isActive={isFocused}>
      {useNativeToolbar && (
        <Stack.Screen
          options={{
            headerShown: true,
            headerTransparent: true,
            headerTitle: "",
            // Without glass behind them, the stack's blue tint is hard to read over the photo.
            ...(!isLiquidGlassSupported && { headerTintColor: "rgba(211, 211, 211, 0.9)" }),
            unstable_headerRightItems: () =>
              screenName === "routeDetails"
                ? [
                    {
                      type: "menu",
                      label: "",
                      sharesBackground: false,
                      icon: { type: "sfSymbol", name: "ellipsis" },
                      accessibilityLabel: translate("routes.routeActions") ?? undefined,
                      menu: {
                        // expo-router makes menus single-selection by default, which ticks the last item tapped.
                        multiselectable: true,
                        items: routeDetailsActions.map((action) => ({
                          type: "action" as const,
                          label: action.title ?? "",
                          icon: { type: "sfSymbol" as const, name: action.systemIcon },
                          onPress: action.onPress,
                        })),
                      },
                    },
                  ]
                : [
                    {
                      type: "button",
                      label: "",
                      sharesBackground: false,
                      tintColor: isFavorite ? color.palette.orangeMuted : undefined,
                      icon: { type: "sfSymbol", name: "star" },
                      accessibilityLabel: translate("favorites.title") ?? undefined,
                      onPress: handleFavoritePress,
                    },
                    {
                      type: "menu",
                      label: "",
                      sharesBackground: false,
                      // Badges need iOS 26, so older versions tint the glyph instead.
                      tintColor: isFilterActive && !isLiquidGlassSupported ? color.palette.orange : undefined,
                      // The default red reads as an alert, so use the filter icon's orange instead.
                      badge:
                        isFilterActive && isLiquidGlassSupported
                          ? {
                              value: String(filterCount),
                              style: {
                                backgroundColor: color.palette.orange,
                                color: color.palette.black,
                                fontSize: 12,
                                fontWeight: "600",
                              },
                            }
                          : undefined,
                      icon: { type: "sfSymbol", name: "ellipsis" },
                      accessibilityLabel: translate("routes.routeActions") ?? undefined,
                      menu: {
                        multiselectable: true,
                        items: [
                          {
                            type: "action",
                            label: translate("fares.title") ?? "",
                            icon: { type: "sfSymbol", name: "shekelsign" },
                            onPress: openFaresSheet,
                          },
                          {
                            type: "action",
                            label: isFilterActive
                              ? `${translate("routes.filter")} (${filterCount})`
                              : (translate("routes.filter") ?? ""),
                            icon: { type: "sfSymbol", name: "line.3.horizontal.decrease" },
                            state: isFilterActive ? "on" : "off",
                            onPress: openFilterSheet,
                          },
                          ...stationActions.map((action) => ({
                            type: "action" as const,
                            label: action.title ?? "",
                            icon: { type: "sfSymbol" as const, name: action.systemIcon },
                            onPress: action.onPress,
                          })),
                        ],
                      },
                    },
                  ],
          }}
        />
      )}

      <View style={{ zIndex: 0 }}>
        <Animated.View sharedTransitionTag={sharedTag("photo")}>
          <ImageBackground
            source={originStation?.image}
            style={{
              width: "100%",
              height: screenName !== "activeRide" ? 200 : 155,
            }}
          >
            <LinearGradient style={styles.gradient} colors={["rgba(0, 0, 0, 0.75)", "rgba(0, 0, 0, 0.05)"]} />
          </ImageBackground>
        </Animated.View>

        {screenName !== "activeRide" && !useNativeToolbar && (
          <View
            style={{
              position: "absolute",
              top: insets.top,
              left: 0,
              right: 0,
              flexDirection: "row",
              justifyContent: "space-between",
              alignItems: "center",
              paddingHorizontal: spacing[4],
              zIndex: 1000,
            }}
            accessibilityRole="header"
            accessibilityLabel={screenName === "routeDetails" ? translate("routes.routeDetails") : translate("plan.title")}
          >
            {/* Back Button */}
            <HeaderBackButton sharedTransitionTag={sharedTag("back")} />

            {/* Right Icons */}
            {/* TODO: Check this on iOS 18 & Android */}
            <View style={{ flexDirection: "row", alignItems: "center", gap: spacing[4] }} accessibilityRole="toolbar">
              {renderHeaderRight()}
            </View>
          </View>
        )}
      </View>

      <Animated.View
        sharedTransitionTag={sharedTag("stations", !!sharedTagPrefix)}
        style={{ top: -20, marginBottom: -30, zIndex: 5 }}
      >
        <View style={[styles.routeDetailsWrapper, style]}>
          <RouteStationNameButton
            disabled={routeEditDisabled}
            onPress={changeOriginStation}
            buttonScale={stationCardScale}
            style={styles.routeDetailsStation}
            name={originName}
            shortName={originStation?.shortName?.[stationLocale]}
            accessibilityLabel={`${translate("plan.origin")}: ${originName}`}
            accessibilityHint={translate("plan.selectStation")}
          />

          <Pressable
            hitSlop={{
              top: spacing[2],
              bottom: spacing[2],
              left: spacing[2],
              right: spacing[2],
            }}
            onPress={swapDirection}
            style={styles.routeInfoCircleWrapper}
            disabled={routeEditDisabled}
            accessibilityLabel={translate("plan.switchStations")}
            accessibilityHint={translate("plan.switchStationsHint")}
          >
            <GlassView isInteractive={!routeEditDisabled} style={styles.routeInfoCircle} tintColor={glassTint}>
              <Image source={arrowIcon} style={styles.arrowIcon} />
            </GlassView>
          </Pressable>

          <RouteStationNameButton
            disabled={routeEditDisabled}
            onPress={changeDestinationStation}
            buttonScale={stationCardScale}
            style={styles.routeDetailsStation}
            name={destinationName}
            shortName={destinationStation?.shortName?.[stationLocale]}
            accessibilityLabel={`${translate("plan.destination")}: ${destinationName}`}
            accessibilityHint={translate("plan.selectStation")}
          />
        </View>
      </Animated.View>
    </SharedTransitionBoundary>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  headerMenuIcon: {
    width: 23,
    height: 23,
    resizeMode: "contain",
    tintColor: "lightgrey",
    opacity: 0.9,
  },
  // No badge outside iOS 26, so the glyph itself carries the active filter.
  headerMenuIconActive: {
    tintColor: theme.colors.palette.orange,
    opacity: 1,
  },
  routeDetailsWrapper: {
    flexDirection: "row",
    justifyContent: "center",
    alignItems: "center",
    gap: theme.spacing[5],
  },
  routeDetailsStation: {
    flex: 1,
    padding: theme.spacing[2],
    backgroundColor: theme.colors.secondaryLighter,
    borderRadius: 25,
    shadowOffset: { width: 0, height: 1 },
    shadowColor: theme.colors.dim,
    shadowRadius: 1,
    shadowOpacity: rt.themeName === "dark" ? 0 : 0.45,
    elevation: 3,
    zIndex: 0,
  },
  routeInfoCircleWrapper: {
    position: "absolute",
    zIndex: 5,
  },
  routeInfoCircle: {
    width: 34,
    height: 34,
    alignItems: "center",
    justifyContent: "center",
    // Glass takes its color from `tintColor`; a fill would show as a solid disc behind it.
    backgroundColor: isLiquidGlassSupported ? undefined : theme.colors.secondary,
    borderRadius: 25,
    elevation: 3,
  },
  arrowIcon: {
    width: 15,
    height: 15,
    tintColor: theme.colors.whiteText,
    transform: rt.rtl ? [] : [{ rotate: "180deg" }],
  },
  gradient: {
    height: "100%",
    position: "absolute",
    left: 0,
    right: 0,
    top: 0,
    opacity: 1,
  },
}))
