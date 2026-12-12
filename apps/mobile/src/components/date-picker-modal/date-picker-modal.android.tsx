import { useEffect, useRef, useState } from "react"
import { Modal, Pressable, View, type ViewStyle } from "react-native"
import { StyleSheet, useUnistyles } from "react-native-unistyles"
import { useShallow } from "zustand/react/shallow"
import { useRoutePlanStore } from "@/models"
import { dateLocale, translate } from "@/i18n"
import { color } from "@/theme"
import DatePicker from "react-native-date-picker"
import { Button } from "@/components/button/button"
import { Text } from "@/components/text/text"
import { dismissedDate, openingDate } from "./date-picker-draft"

export interface DatePickerModalProps {
  isVisible: boolean
  onConfirm: (date: Date) => void
  onCancel: () => void
  minimumDate?: Date
  style?: ViewStyle
}

export function DatePickerModal({ isVisible, onConfirm, onCancel, minimumDate }: DatePickerModalProps) {
  const { rt, theme } = useUnistyles()
  const isDarkMode = rt.themeName === "dark"
  const rippleColor = isDarkMode ? "rgba(255,255,255,0.12)" : "rgba(0,0,0,0.1)"
  const { setDateType, dateType, date } = useRoutePlanStore(
    useShallow((s) => ({ setDateType: s.setDateType, dateType: s.dateType, date: s.date })),
  )
  const [selectedTab, setSelectedTab] = useState(dateType === "arrival" ? 1 : 0)
  const [modalDate, setModalDate] = useState(new Date())
  // What the wheel opened on, and whether the rider moved it since
  const opened = useRef(modalDate)
  const touched = useRef(false)

  useEffect(() => {
    if (isVisible) {
      setSelectedTab(dateType === "arrival" ? 1 : 0)
      opened.current = openingDate(date, new Date())
      touched.current = false
      setModalDate(opened.current)
    }
  }, [isVisible])

  // Back keeps a moved date, as on native Android; only Cancel drops it
  const onBack = () => {
    const kept = dismissedDate(opened.current, modalDate, touched.current)
    if (kept) onConfirm(kept)
    else onCancel()
  }

  const onDateTypeChange = (selectedTabIndex: number) => {
    setSelectedTab(selectedTabIndex)
    setDateType(selectedTabIndex === 0 ? "departure" : "arrival")
  }

  return (
    <Modal visible={isVisible} transparent animationType="fade" onRequestClose={onBack}>
      <View style={styles.modalOverlay}>
        <View style={styles.modalWrapper}>
          <View style={styles.content}>
            <View style={styles.tabRow}>
              <Pressable
                style={[styles.tab, selectedTab === 0 ? styles.activeTab : styles.inactiveTab]}
                onPress={() => onDateTypeChange(0)}
                android_ripple={{ color: rippleColor }}
              >
                <Text tx="plan.leaveAt" style={styles.tabText} />
              </Pressable>
              <Pressable
                style={[styles.tab, selectedTab === 1 ? styles.activeTab : styles.inactiveTab]}
                onPress={() => onDateTypeChange(1)}
                android_ripple={{ color: rippleColor }}
              >
                <Text tx="plan.arriveAt" style={styles.tabText} />
              </Pressable>
            </View>
            <View
              onTouchStart={() => {
                touched.current = true
              }}
            >
              <DatePicker
                date={modalDate}
                onDateChange={setModalDate}
                minuteInterval={15}
                locale={dateLocale}
                mode="datetime"
                minimumDate={minimumDate}
                style={styles.datePicker}
              />
            </View>

            <View style={styles.actionsRow}>
              <Button
                title={translate("common.cancel")}
                onPress={onCancel}
                style={styles.cancelButton}
                containerStyle={styles.cancelButtonContainer}
                textStyle={{ color: isDarkMode ? color.dim : theme.colors.accentText }}
                size="small"
              />
              <Button title={translate("common.set")} onPress={() => onConfirm(modalDate)} size="small" />
            </View>
          </View>
        </View>
      </View>
    </Modal>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  modalOverlay: {
    flex: 1,
    backgroundColor: "rgba(0,0,0,0.6)",
    justifyContent: "center",
    alignItems: "center",
  },
  modalWrapper: {
    minHeight: 285,
    alignSelf: "center",
    justifyContent: "center",
    alignItems: "center",
    backgroundColor: theme.colors.secondaryBackground,
    borderRadius: 8,
    shadowOffset: { width: 0, height: 1 },
    shadowColor: theme.colors.palette.black,
    shadowRadius: 2,
    shadowOpacity: 0.45,
    elevation: 6,
  },
  content: {
    padding: theme.spacing[2],
  },
  tabRow: {
    flexDirection: "row",
  },
  tab: {
    flex: 1,
    height: 40,
    backgroundColor: rt.themeName === "dark" ? "#1c1c1e" : "#fff",
    borderBottomWidth: 2,
  },
  activeTab: {
    borderBottomColor: theme.colors.primary,
  },
  inactiveTab: {
    borderBottomColor: "transparent",
  },
  tabText: {
    fontFamily: "sans-serif-medium",
    fontSize: 14,
    fontWeight: "600",
    color: rt.themeName === "dark" ? theme.colors.palette.white : theme.colors.palette.black,
    textAlign: "center",
    textTransform: "uppercase",
    lineHeight: 40,
  },
  datePicker: {
    alignSelf: "center",
    marginVertical: theme.spacing[4],
  },
  actionsRow: {
    flexDirection: "row",
    justifyContent: "space-around",
    height: 40,
  },
  cancelButton: {
    backgroundColor: rt.themeName === "dark" ? "#1c1c1e" : "#fff",
    borderWidth: 1,
    borderColor: rt.themeName === "dark" ? "#111111" : "#e5e5e9",
  },
  cancelButtonContainer: {
    marginEnd: theme.spacing[1],
  },
}))
