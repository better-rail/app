import React, { useRef } from "react"
import { ViewStyle } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import DateTimePickerModal from "react-native-modal-datetime-picker"
import SegmentedControl from "@expo/ui/community/segmented-control"
import { useShallow } from "zustand/react/shallow"
import type { DateType } from "@/models"
import { useRoutePlanStore } from "@/models"
import { dateLocale, translate } from "@/i18n"
import HapticFeedback from "react-native-haptic-feedback"

// A dictionary to set the date type according to the segmented control selected index
const DATE_TYPE: { [key: number]: DateType } = { 0: "departure", 1: "arrival" }

export interface DatePickerModalProps {
  isVisible: boolean
  onConfirm: (date: Date) => void
  onCancel: () => void
  minimumDate?: Date
  style?: ViewStyle
}

export function DatePickerModal(props: DatePickerModalProps) {
  const { dateType, date, setDateType } = useRoutePlanStore(
    useShallow((s) => ({ dateType: s.dateType, date: s.date, setDateType: s.setDateType })),
  )
  const { isVisible, onConfirm, onCancel, minimumDate } = props
  // The wheel's latest date: a backdrop tap keeps it, as swiping the native app's sheet away does
  const picked = useRef<Date | null>(null)

  return (
    // Commit on close only — forwarding the picker's live onChange would
    // re-key the planner's route prefetch on every scroll tick and spam the API.
    <DateTimePickerModal
      isVisible={isVisible}
      mode="datetime"
      date={date}
      onChange={(newDate) => {
        picked.current = newDate
      }}
      onConfirm={(newDate) => {
        picked.current = null
        onConfirm(newDate)
      }}
      onCancel={() => {
        const newDate = picked.current
        picked.current = null
        if (newDate) onConfirm(newDate)
        else onCancel()
      }}
      locale={dateLocale}
      minimumDate={minimumDate}
      minuteInterval={15}
      customHeaderIOS={() => (
        <SegmentedControl
          values={[translate("plan.leaveAt"), translate("plan.arriveAt")]}
          selectedIndex={dateType === "departure" ? 0 : 1}
          onChange={(event) => {
            setDateType(DATE_TYPE[event.nativeEvent.selectedSegmentIndex])
            HapticFeedback.trigger("impactLight")
          }}
          style={styles.segmentedControl}
        />
      )}
      customCancelButtonIOS={() => null}
      confirmTextIOS={translate("common.ok")}
    />
  )
}

const styles = StyleSheet.create((theme) => ({
  segmentedControl: {
    marginHorizontal: theme.spacing[3],
    marginTop: theme.spacing[3],
    marginBottom: -6,
  },
}))
