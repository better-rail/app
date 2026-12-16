import React from "react"
import { View, Image, ViewStyle, Alert } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { Text, ChangeDirectionButton } from "@/components"
import { color, spacing, fontScale } from "@/theme"
import { intervalToDuration, formatDuration, addMinutes, millisecondsToMinutes, milliseconds, Duration } from "date-fns"
import { dateFnsLocalization, translate, userLocale } from "@/i18n"
import { Train } from "@/services/api"
import { useRouter } from "expo-router"
import HapticFeedback from "react-native-haptic-feedback"
import { trackEvent } from "@/services/analytics"
import { alternativeChangeStations, easyPlatformChanges, trainStartStation } from "./alternative-change-stations"
import { acrossTheIsland } from "@/data/island-platforms"
import { connectionStatus } from "./connection-status"
import { stationDelay } from "@/utils/helpers/station-delay"
import { labelFontStyle, subheadingFontStyle } from "@/theme/theme-fonts"

const importantIcon = require("../../../../assets/important.png")
const clockIcon = require("../../../../assets/clock.png")
const infoIcon = require("../../../../assets/info.png")
const walkingIcon = require("../../../../assets/walking.png")

const SAFE_DURATION_MINS = 3

type RouteExchangeProps = {
  stationName: string
  arrivalPlatform: number
  departurePlatform: number
  firstTrain: Train
  secondTrain: Train
  isRideOnThisRoute: boolean
  style?: ViewStyle
}

export const RouteExchangeDetails = (props: RouteExchangeProps) => {
  const { stationName, arrivalPlatform, departurePlatform, firstTrain, secondTrain, isRideOnThisRoute, style } = props
  const router = useRouter()
  const alternatives = alternativeChangeStations(firstTrain, secondTrain)

  const onChangeStationPress = () => {
    const currentStationId = String(firstTrain.destinationStationId)
    // Keep the stations in the order the first train reaches them
    const runOrder = firstTrain.routeStations.map((s) => String(s.stationId))
    const stationIds = [currentStationId, ...alternatives].sort((a, b) => runOrder.indexOf(a) - runOrder.indexOf(b))
    const platformChanges = Object.entries(easyPlatformChanges(firstTrain, secondTrain, stationIds))
    const idsWith = (change: string) =>
      platformChanges
        .filter(([, c]) => c === change)
        .map(([id]) => id)
        .join(",")
    if (isRideOnThisRoute) {
      Alert.alert(translate("ride.changeStationBlockedTitle"), translate("ride.changeStationBlockedMessage"))
      return
    }
    HapticFeedback.trigger("impactLight")
    trackEvent("change_station_btn_press")
    router.push({
      pathname: "/select-station",
      params: {
        selectionType: "via",
        stationIds: stationIds.join(","),
        currentStationId,
        trainStartId: trainStartStation(secondTrain),
        samePlatformIds: idsWith("same"),
        acrossPlatformIds: idsWith("across"),
      },
    })
  }

  const platformDetailText = (() => {
    if (arrivalPlatform === departurePlatform) {
      return `${translate("routeDetails.platformStay")} ${arrivalPlatform}`
    } else {
      return `${translate("routeDetails.platformChange")} ${departurePlatform}`
    }
  })()

  // Both platforms share one island, so there's no bridge or underpass to cross
  const isAcrossTheIsland = acrossTheIsland(String(firstTrain.destinationStationId), arrivalPlatform, departurePlatform)

  const expectedArrival = addMinutes(firstTrain.arrivalTime, stationDelay(firstTrain, firstTrain.destinationStationId))
  const expectedDeparture = addMinutes(secondTrain.departureTime, stationDelay(secondTrain, secondTrain.originStationId))
  // The delays put the connecting train's departure at or before our arrival
  const isExchangeMissed = expectedArrival >= expectedDeparture

  const exchangeDuration = isExchangeMissed
    ? intervalToDuration({ start: 0, end: 0 })
    : intervalToDuration({ start: expectedArrival, end: expectedDeparture })

  const formattedDuration = formatDuration(exchangeDuration, {
    locale: dateFnsLocalization,
  })
  // Hebrew attaches כ with a hyphen before digits ("כ-5 דקות") but directly before words ("כשתי דקות")
  const exchangeDurationText = userLocale === "he" && /^\d/.test(formattedDuration) ? `-${formattedDuration}` : formattedDuration

  const isExchangeSafe = (() => {
    const exchangeMs = milliseconds(exchangeDuration)
    return millisecondsToMinutes(exchangeMs) >= SAFE_DURATION_MINS
  })()

  // The live positions replace the delay-based guess when they say more. Re-renders with each route refetch.
  const liveStatus = isExchangeSafe ? "unknown" : connectionStatus(firstTrain, secondTrain, Date.now())

  return (
    <View style={[styles.wrapper, style]}>
      {alternatives.length === 0 && (
        <ChangeDirectionButton
          buttonStyle={styles.icon}
          disabled
          accessible={false}
          accessibilityElementsHidden
          importantForAccessibility="no-hide-descendants"
        />
      )}
      {alternatives.length > 0 && (
        <ChangeDirectionButton
          testID="change-station-button"
          buttonStyle={styles.icon}
          onPress={onChangeStationPress}
          accessibilityLabel={translate("routeDetails.changeStation")}
          accessibilityHint={translate("routeDetails.changeStationHint")}
        />
      )}
      <View style={styles.details}>
        <Text style={styles.stationName} maxFontSizeMultiplier={1.2}>
          {translate("routeDetails.changeAt")}
          {stationName}
        </Text>
        <View style={styles.infoWrapper}>
          <View style={[styles.infoDetailWrapper, { marginBottom: spacing[1] }]}>
            <Image style={styles.infoIcon} source={importantIcon} />
            <Text style={styles.infoText} maxFontSizeMultiplier={1.2}>
              {platformDetailText}
            </Text>
          </View>
          {isAcrossTheIsland && (
            <View style={[styles.infoDetailWrapper, { marginBottom: spacing[1] }]}>
              <Image style={styles.infoIcon} source={walkingIcon} />
              <Text style={styles.infoText} maxFontSizeMultiplier={1.2}>
                {translate("routeDetails.acrossPlatform")}
              </Text>
            </View>
          )}
          {!isExchangeMissed && liveStatus === "unknown" && (
            <View
              style={[
                styles.infoDetailWrapper,
                {
                  marginBottom: isExchangeSafe ? (fontScale > 1 ? spacing[3] : 0) : spacing[1],
                },
              ]}
            >
              <Image style={styles.infoIcon} source={clockIcon} />
              <Text style={styles.infoText} maxFontSizeMultiplier={1.2}>
                {translate("routeDetails.waitingTime", { duration: exchangeDurationText })}
              </Text>
            </View>
          )}
          {liveStatus === "stillAtStation" && (
            <View style={[styles.infoDetailWrapper, { marginBottom: fontScale > 1 ? spacing[3] : 0 }]}>
              <Image style={[styles.infoIcon, styles.liveIcon]} source={infoIcon} />
              <Text style={[styles.infoText, styles.liveText]} maxFontSizeMultiplier={1.2}>
                {translate("routeDetails.connectionStillAtStation")}
              </Text>
            </View>
          )}
          {!isExchangeSafe && liveStatus !== "stillAtStation" && (
            <View style={[styles.infoDetailWrapper, { marginBottom: fontScale > 1 ? spacing[3] : 0 }]}>
              <Image style={[styles.infoIcon, { tintColor: color.error }]} source={infoIcon} />
              <Text style={[styles.infoText, styles.warningText]} maxFontSizeMultiplier={1.2}>
                {translate(
                  liveStatus === "left"
                    ? "routeDetails.connectionLeft"
                    : isExchangeMissed
                      ? "routeDetails.missedChange"
                      : "routeDetails.unsafeChange",
                )}
              </Text>
            </View>
          )}
        </View>
      </View>
    </View>
  )
}

// Amber for "not settled yet": dark enough to read on the light card, bright on the dark one
const warningColor = (themeName?: string) => (themeName === "dark" ? "#FFD60A" : "#9A5800")

const styles = StyleSheet.create((theme, rt) => ({
  wrapper: {
    width: "100%",
    flexDirection: "row",
    justifyContent: "center",
    alignItems: "center",
    padding: theme.spacing[4],
    backgroundColor: theme.colors.secondaryLighter,
  },
  icon: {
    marginEnd: theme.spacing[2],
    flexShrink: 0,
    transform: [{ rotate: "90deg" }, { scale: 0.95 }],
    shadowOpacity: 0,
    elevation: 0,
  },
  details: {
    flexShrink: 1,
    minWidth: 0,
  },
  infoWrapper: {
    alignItems: "flex-start",
  },
  stationName: {
    marginBottom: theme.spacing[1],
    ...subheadingFontStyle(theme, 18),
    textAlign: "left",
  },
  infoDetailWrapper: {
    flexDirection: "row",
    alignItems: "center",
  },
  infoText: {
    ...labelFontStyle(theme, 16),
    flexShrink: 1,
  },
  // Its own style, since the bold preset would lose to the theme font's weight
  warningText: {
    ...labelFontStyle(theme, 16, "bold"),
    color: theme.colors.error,
  },
  liveText: {
    ...labelFontStyle(theme, 16, "bold"),
    color: warningColor(rt.themeName),
  },
  liveIcon: {
    tintColor: warningColor(rt.themeName),
  },
  infoIcon: {
    width: 25,
    height: 25,
    marginEnd: 5,
    opacity: 1,
  },
}))
