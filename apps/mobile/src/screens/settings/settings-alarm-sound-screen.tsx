import { useCallback, useEffect, useReducer } from "react"
import { Alert, AppState, Platform, View } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { useFocusEffect } from "expo-router"
import HapticFeedback from "react-native-haptic-feedback"
import { Screen } from "@/components"
import { translate } from "@/i18n"
import { useSettingsStore } from "@/models/settings/settings"
import { applyArrivalAlarmSound } from "@/models/ride/arrival-alarm"
import { ARRIVAL_ALARM_SOUNDS, type ArrivalAlarmSound } from "@/utils/arrival-alarm-sounds"
import {
  onArrivalAlarmSoundPreviewEnded,
  previewArrivalAlarmSound,
  stopArrivalAlarmSoundPreview,
} from "@/utils/arrival-alarm-native"
import { trackEvent } from "@/services/analytics"
import { SettingBox } from "./components/settings-box"
import { PlayingIndicator } from "./components/playing-indicator"
import { alarmSoundPreviewReducer } from "./alarm-sound-preview"
import { settingsStyles } from "./settings-styles"

/** Picks what the arrival alarm rings with. Each tap plays the sound once; tapping the one playing stops it. */
export function AlarmSoundScreen() {
  const selected = useSettingsStore((state) => state.arrivalAlarmSound)
  const { preview, play, stop } = useAlarmSoundPreview()
  const playingText = translate("alarmSound.playing") ?? undefined

  const choose = (sound: ArrivalAlarmSound) => {
    HapticFeedback.trigger("selection")
    if (preview?.sound === sound && selected === sound) {
      stop()
      return
    }

    useSettingsStore.getState().setArrivalAlarmSound(sound)
    play(sound)
    if (sound !== selected) trackEvent("arrival_alarm_sound_changed", { sound })
    applyArrivalAlarmSound().then((result) => {
      if (result === "failed") Alert.alert(translate("ride.alarmFailed"))
    })
  }

  return (
    <Screen
      testID="alarm-sound-settings-screen"
      style={styles.root}
      preset="scroll"
      unsafe={true}
      statusBar={Platform.select({ ios: "light-content" })}
    >
      <View style={settingsStyles.group}>
        {ARRIVAL_ALARM_SOUNDS.map((sound, index) => {
          const isPlaying = preview?.playing === true && preview.sound === sound
          return (
            <SettingBox
              key={sound}
              testID={`alarm-sound-${sound}`}
              first={index === 0}
              last={index === ARRIVAL_ALARM_SOUNDS.length - 1}
              title={translate(`alarmSound.names.${sound}`) ?? ""}
              checkmark={selected === sound}
              accessibilityValue={isPlaying ? { text: playingText } : undefined}
              accessory={isPlaying && <PlayingIndicator testID={`alarm-sound-playing-${sound}`} />}
              onPress={() => choose(sound)}
            />
          )
        })}
      </View>
    </Screen>
  )
}

// Shared across visits to the screen, so a preview's end that arrives late can't match a new one.
let lastPreviewId = 0

/** The sound previewing, if any. Stops when the screen loses focus or the app leaves the foreground. */
function useAlarmSoundPreview() {
  const [preview, dispatch] = useReducer(alarmSoundPreviewReducer, null)

  useEffect(() => onArrivalAlarmSoundPreviewEnded((id) => dispatch({ type: "ended", id })), [])

  const stop = useCallback(() => {
    dispatch({ type: "stop" })
    stopArrivalAlarmSoundPreview()
  }, [])

  useFocusEffect(
    useCallback(() => {
      const subscription = AppState.addEventListener("change", (state) => {
        if (state !== "active") stop()
      })
      return () => {
        subscription.remove()
        stop()
      }
    }, [stop]),
  )

  const play = (sound: ArrivalAlarmSound) => {
    const id = ++lastPreviewId
    dispatch({ type: "play", sound, id })
    previewArrivalAlarmSound(sound, id)
      .catch(() => false)
      .then((isPlaying) => dispatch({ type: "started", id, isPlaying }))
  }

  return { preview, play, stop }
}

const styles = StyleSheet.create((theme) => ({
  root: {
    flex: 1,
    paddingTop: theme.spacing[4],
    paddingHorizontal: theme.spacing[4],
  },
}))
