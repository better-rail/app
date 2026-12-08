import { useEffect, useState } from "react"
import { Image, Platform, TouchableOpacity, View } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { useRouter } from "expo-router"
import * as storage from "@/utils/storage"
import { trackEvent } from "@/services/analytics"
import { spacing } from "@/theme"
import { Chip, Text } from "@/components"
import { useShallow } from "zustand/react/shallow"
import { useRoutePlanStore, useRideStore, useSettingsStore, filterUnseenUrgentMessages } from "@/models"
import { translate, userLocale } from "@/i18n"
import { ImportantAnnouncementBar } from "./Important-announcement-bar"
import { railApi } from "@/services/api"
import { HIDE_RAIL_SERVICE_UPDATES } from "@/config/features"
import { useQuery } from "react-query"
import { head, isEmpty } from "lodash"
import { useNavigationParamsStore } from "@/models/navigation-params/navigation-params"
import { UpcomingVoucherChip } from "./upcoming-voucher-chip"
import { GlassView } from "expo-glass-effect"
import { isLiquidGlassSupported } from "@/utils/liquid-glass"

const TRAIN_ICON = require("../../../assets/train.ios.png")
const SPARKLES_ICON = require("../../../assets/sparkles.png")
const UPDATES_ICON = require("../../../assets/updates.png")
const SETTINGS_ICON = require("../../../assets/settings.png")

// DEBUG: force-show the "new" badge regardless of its normal display conditions. Set back to false before shipping.
const DEBUG_FORCE_NEW_BADGE = false

interface PlannerScreenHeaderProps {
  /** "photos" floats the icons in glass circles over a photo */
  variant?: "classic" | "photos"
}

export function PlannerScreenHeader({ variant = "classic" }: PlannerScreenHeaderProps) {
  const isPhotos = variant === "photos"
  const { origin, destination } = useRoutePlanStore(useShallow((s) => ({ origin: s.origin, destination: s.destination })))
  const {
    route: rideRoute,
    canRunLiveActivities,
    originId: rideOriginId,
    destinationId: rideDestinationId,
    rideCount,
  } = useRideStore(
    useShallow((s) => ({
      route: s.route,
      canRunLiveActivities: s.canRunLiveActivities,
      originId: s.originId,
      destinationId: s.destinationId,
      rideCount: s.rideCount,
    })),
  )
  const seenUrgentMessagesIds = useSettingsStore((s) => s.seenUrgentMessagesIds)
  const router = useRouter()
  const [displayNewBadge, setDisplayNewBadge] = useState(false)

  const { data: popupMessages, isFetched: didFetchPopupMessages } = useQuery(
    ["announcements", "urgent"],
    () => railApi.getPopupMessages(userLocale),
    { enabled: !HIDE_RAIL_SERVICE_UPDATES },
  )

  // Filter unseen urgent messages from the popup messages
  const unseenUrgentMessages = popupMessages ? filterUnseenUrgentMessages(popupMessages, seenUrgentMessagesIds) : []
  const hasUnseenUrgentMessages = !isEmpty(unseenUrgentMessages)
  const showUrgentBar = !HIDE_RAIL_SERVICE_UPDATES && hasUnseenUrgentMessages

  // Unseen urgent messages suppress the "new" badge. That answer only arrives with the popup
  // messages response, so hold the badge back until the query settles — rendering it beforehand
  // shows it on every launch and then yanks it away the moment the response lands.
  // Once the user has started a live ride they already know the feature, so never show it again.
  const hasStartedRide = rideCount > 0 || !!rideRoute
  const showNewBadge =
    displayNewBadge && !hasStartedRide && (HIDE_RAIL_SERVICE_UPDATES || (didFetchPopupMessages && !hasUnseenUrgentMessages))

  useEffect(() => {
    // display the "new" badge if the user has stations selected (not the initial launch),
    // and they haven't seen the live announcement screen yet,
    // and the user can run live activities (iOS only)
    if (origin && destination) {
      if (canRunLiveActivities) {
        storage.load("seenLiveAnnouncement").then((hasSeenLiveAnnouncementScreen) => {
          if (!hasSeenLiveAnnouncementScreen) setDisplayNewBadge(true)
        })
      }
    }
  }, [])

  useEffect(() => {
    storage.load("appInstallDate").then((installDate) => {
      if (!installDate) {
        storage.save("appInstallDate", new Date().toISOString())
      }
    })
  }, [])

  const openAnnouncements = () => {
    router.push("/announcements")
    trackEvent("announcements_icon_pressed")
  }

  const openSettings = () => {
    router.push("/settings")
    trackEvent("settings_icon_pressed")
  }

  return (
    <>
      <View style={styles.headerWrapper}>
        <View style={{ flex: 1, flexDirection: "row", alignItems: "center", gap: spacing[2] }}>
          {showUrgentBar && !rideRoute && <ImportantAnnouncementBar title={head(unseenUrgentMessages)?.messageBody ?? ""} />}
        </View>
        {rideRoute && (
          <Chip
            variant="success"
            style={{ marginStart: spacing[2] }}
            onPress={() => {
              useNavigationParamsStore.getState().setRouteDetails({
                routeItem: rideRoute as any,
                originId: String(rideOriginId()),
                destinationId: String(rideDestinationId()),
              })
              router.push("/active-ride")
              trackEvent("open_live_ride_modal_pressed")
            }}
          >
            {Platform.OS === "ios" && <Image source={TRAIN_ICON} style={styles.liveButtonImage} />}
            <Text style={{ color: "white", fontWeight: "500", marginVertical: spacing[1] }} tx="ride.live" />
          </Chip>
        )}
        <UpcomingVoucherChip />
        {(DEBUG_FORCE_NEW_BADGE || showNewBadge) && (
          <Chip variant="primary" style={{ marginStart: spacing[2] }} onPress={() => router.push("/live-announcement")}>
            <Image source={SPARKLES_ICON} style={{ height: 16, width: 16, marginEnd: spacing[2], tintColor: "white" }} />
            <Text style={{ color: "white", fontWeight: "500", marginVertical: spacing[1] }} tx="common.new" />
          </Chip>
        )}
        {!HIDE_RAIL_SERVICE_UPDATES && (
          <TouchableOpacity
            testID="open-announcements-button"
            onPress={openAnnouncements}
            activeOpacity={0.8}
            accessibilityLabel={translate("routes.updates")}
          >
            <HeaderIcon source={UPDATES_ICON} isPhotos={isPhotos} />
          </TouchableOpacity>
        )}
        <TouchableOpacity
          testID="open-settings-button"
          onPress={openSettings}
          activeOpacity={0.8}
          accessibilityLabel={translate("settings.title")}
        >
          <HeaderIcon source={SETTINGS_ICON} isPhotos={isPhotos} />
        </TouchableOpacity>
      </View>
    </>
  )
}

function HeaderIcon({ source, isPhotos }: { source: number; isPhotos: boolean }) {
  if (!isPhotos) return <Image source={source} style={styles.headerIconImage} />

  const icon = <Image source={source} style={styles.photoIconImage} />
  if (isLiquidGlassSupported) {
    return (
      <GlassView glassEffectStyle="clear" style={styles.photoIconCircle}>
        {icon}
      </GlassView>
    )
  }
  return <View style={[styles.photoIconCircle, styles.photoIconFallback]}>{icon}</View>
}

const styles = StyleSheet.create((theme, rt) => {
  const headerIconSize = rt.fontScale > 1.15 ? 30 : 25

  return {
    headerWrapper: {
      flexDirection: "row",
      justifyContent: "flex-end",
      alignItems: "center",
      minHeight: 40,
      marginBottom: theme.spacing[2],
    },
    headerIconImage: {
      width: headerIconSize,
      height: headerIconSize,
      marginStart: theme.spacing[3],
      tintColor: theme.colors.accentText,
      opacity: 0.7,
      transform: rt.rtl ? [{ rotateY: "180deg" }] : undefined,
    },
    photoIconCircle: {
      width: headerIconSize + 18,
      height: headerIconSize + 18,
      borderRadius: (headerIconSize + 18) / 2,
      marginStart: theme.spacing[2],
      alignItems: "center",
      justifyContent: "center",
      overflow: "hidden",
    },
    photoIconFallback: {
      backgroundColor: "rgba(0, 0, 0, 0.35)",
      borderWidth: StyleSheet.hairlineWidth,
      borderColor: "rgba(255, 255, 255, 0.35)",
    },
    photoIconImage: {
      width: headerIconSize * 0.85,
      height: headerIconSize * 0.85,
      tintColor: theme.colors.palette.white,
      transform: rt.rtl ? [{ rotateY: "180deg" }] : undefined,
    },
    liveButtonImage: {
      width: 22.5,
      height: 14,
      marginEnd: rt.rtl ? theme.spacing[1] : theme.spacing[2],
      tintColor: "white",
      transform: rt.rtl ? [{ rotateY: "220deg" }] : undefined,
    },
  }
})
