import { useEffect, useState } from "react"
import { Pressable, type PressableProps, Image, ActivityIndicator, Platform, View, type ViewStyle } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { Text, BottomScreenSheet } from "@/components"
import { useRouter } from "expo-router"
import { useShallow } from "zustand/react/shallow"
import { useRideStore } from "@/models"
import { translate } from "@/i18n"
import { trackEvent } from "@/services/analytics"
import { GlassView } from "expo-glass-effect"
import { isLiquidGlassSupported, useGlassTint } from "@/utils/liquid-glass"
import { isArrivalAlarmSupported } from "@/utils/arrival-alarm-native"
import { formatTime } from "@/utils/helpers/date-helpers"
import { getNextArrivalAlarmStop } from "@/utils/helpers/arrival-alarm-helpers"
import { ArrivalAlarmButton } from "./arrival-alarm-button"

// TODO: add typings to progress
export function LiveRideSheet(props: { progress; screenName: "routeDetails" | "activeRide"; style?: ViewStyle }) {
  const { id, stopRide, arrivalAlarm } = useRideStore(
    useShallow((s) => ({ id: s.id, stopRide: s.stopRide, arrivalAlarm: s.arrivalAlarm })),
  )
  const { progress, screenName, style } = props

  const router = useRouter()

  const { status, minutesLeft, now } = progress

  const progressText = (() => {
    if (!id) return translate("ride.activatingRide")
    // we don't know which leg of the ride we're on yet, so don't guess between "departs" / "arrives"
    if (status === "loading") return translate("ride.activatingRide")
    if (status === "inTransit" && minutesLeft < 2) {
      return translate("ride.trainArriving")
    } else if (status === "inTransit") {
      return translate("ride.arrivingIn", { minutes: minutesLeft })
    } else if (status === "arrived") {
      return translate("ride.arrived")
    } else if ((status === "waitForTrain" || status === "inExchange") && minutesLeft < 1) {
      return translate("ride.departsNow")
    }

    return translate("ride.departsIn", { minutes: minutesLeft })
  })()

  return (
    <BottomScreenSheet style={style}>
      <View style={styles.progress}>
        <Text style={styles.progressText} maxFontSizeMultiplier={1.2}>
          {progressText}
        </Text>
        {arrivalAlarm && (
          <Text style={styles.alarmText} maxFontSizeMultiplier={1.2}>
            {translate("ride.alarmSetFor", { time: formatTime(getNextArrivalAlarmStop(arrivalAlarm.stops, now).fireDate) })}
          </Text>
        )}
      </View>

      <View style={styles.buttons}>
        {/* Hidden until v3; shown only so an alarm set before updating can be turned off */}
        {id && arrivalAlarm && isArrivalAlarmSupported() && (isLiquidGlassSupported || Platform.OS === "android") && (
          <ArrivalAlarmButton now={now} />
        )}
        <StopButton
          loading={!id}
          onPress={() => {
            stopRide(id)
            trackEvent("stop_live_ride")

            if (screenName === "activeRide") {
              router.back()
            }
          }}
        />
      </View>
    </BottomScreenSheet>
  )
}

const StopButton = (props: { loading: boolean } & PressableProps) => {
  const glassTint = useGlassTint("stop")
  const { loading } = props
  const [isDisabled, setIsDisabled] = useState(loading)

  useEffect(() => {
    let timeout: NodeJS.Timeout

    if (loading) {
      // disable the button for 5 seconds
      // this prevents frequent ride start & stop presses,
      // and gives the request time to fullfill
      timeout = setTimeout(() => {
        setIsDisabled(false)
      }, 5000)
    } else {
      // once the ride has been initiated successfuly,
      // we can enable the stop button
      setIsDisabled(false)
    }

    return () => {
      if (timeout) {
        clearTimeout(timeout)
      }
    }
  }, [loading])

  if (isLiquidGlassSupported) {
    return (
      <Pressable disabled={isDisabled} {...props}>
        <GlassView isInteractive style={styles.stopButton} tintColor={glassTint}>
          {loading ? (
            <ActivityIndicator color="white" />
          ) : (
            <Image source={require("../../../../assets/stop-rect.png")} style={{ width: 17.5, height: 17.5 }} />
          )}
        </GlassView>
      </Pressable>
    )
  }

  return (
    <Pressable disabled={isDisabled} style={styles.stopButton} {...props}>
      {loading ? (
        <ActivityIndicator color="white" />
      ) : (
        <Image source={require("../../../../assets/stop-rect.png")} style={{ width: 17.5, height: 17.5 }} />
      )}
    </Pressable>
  )
}

const styles = StyleSheet.create((theme) => ({
  progress: {
    flexShrink: 1,
  },
  alarmText: {
    fontSize: 14,
    color: theme.colors.text,
    opacity: 0.6,
  },
  buttons: {
    flexDirection: "row",
    alignItems: "center",
    gap: theme.spacing[3],
  },
  progressText: {
    fontSize: 20,
    fontWeight: "bold",
    color: theme.colors.success,
  },
  stopButton: {
    width: 42.5,
    height: 42.5,
    alignItems: "center",
    justifyContent: "center",
    backgroundColor: isLiquidGlassSupported ? undefined : theme.colors.stop,
    borderRadius: 30,
  },
}))
