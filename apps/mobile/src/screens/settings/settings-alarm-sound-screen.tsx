import { useCallback } from "react"
import { Alert, Platform, View } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { useFocusEffect } from "expo-router"
import HapticFeedback from "react-native-haptic-feedback"
import { Screen } from "@/components"
import { translate } from "@/i18n"
import { useSettingsStore } from "@/models/settings/settings"
import { applyArrivalAlarmSound } from "@/models/ride/arrival-alarm"
import { ARRIVAL_ALARM_SOUNDS, type ArrivalAlarmSound } from "@/utils/arrival-alarm-sounds"
import { previewArrivalAlarmSound, stopArrivalAlarmSoundPreview } from "@/utils/arrival-alarm-native"
import { trackEvent } from "@/services/analytics"
import { SettingBox } from "./components/settings-box"
import { settingsStyles } from "./settings-styles"

/** Picks what the arrival alarm rings with. Each tap plays the sound once. */
export function AlarmSoundScreen() {
  const selected = useSettingsStore((state) => state.arrivalAlarmSound)

  // Leaving stops the preview, and moves an alarm that's set to the sound picked last, once rather than on every tap.
  useFocusEffect(
    useCallback(() => {
      const initial = useSettingsStore.getState().arrivalAlarmSound
      return () => {
        stopArrivalAlarmSoundPreview()
        const sound = useSettingsStore.getState().arrivalAlarmSound
        if (sound === initial) return
        trackEvent("arrival_alarm_sound_changed", { sound })
        // The other results keep the alarm as it was, which the ride sheet already explains.
        applyArrivalAlarmSound().then((result) => {
          if (result === "failed") Alert.alert(translate("ride.alarmFailed"))
        })
      }
    }, []),
  )

  const choose = (sound: ArrivalAlarmSound) => {
    HapticFeedback.trigger("selection")
    useSettingsStore.getState().setArrivalAlarmSound(sound)
    previewArrivalAlarmSound(sound).catch(() => {})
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
        {ARRIVAL_ALARM_SOUNDS.map((sound, index) => (
          <SettingBox
            key={sound}
            testID={`alarm-sound-${sound}`}
            first={index === 0}
            last={index === ARRIVAL_ALARM_SOUNDS.length - 1}
            title={translate(`alarmSound.names.${sound}`) ?? ""}
            checkmark={selected === sound}
            onPress={() => choose(sound)}
          />
        ))}
      </View>
    </Screen>
  )
}

const styles = StyleSheet.create((theme) => ({
  root: {
    flex: 1,
    paddingTop: theme.spacing[4],
    paddingHorizontal: theme.spacing[4],
  },
}))
