import { Screen, DatePickerModal, WebsiteHomeHandoff } from "@/components"
import { StyleSheet } from "react-native-unistyles"
import { useSettingsStore } from "@/models"
import { usePlanner } from "./use-planner"
import { ClassicPlanner } from "./classic-planner"
import { PhotoPlanner } from "./photo-planner/photo-planner"

export function PlannerScreen() {
  // One hook for both layouts, so switching the style keeps the swap state, prefetch and effects
  const planner = usePlanner()
  const plannerStyle = useSettingsStore((s) => s.plannerStyle)
  const isPhotos = plannerStyle === "photos"

  return (
    <Screen
      testID="planner-screen"
      style={isPhotos ? undefined : styles.root}
      backgroundColor={isPhotos ? "#000" : undefined}
      unsafe={isPhotos}
      statusBar={isPhotos ? "light-content" : undefined}
    >
      <WebsiteHomeHandoff />
      {isPhotos ? <PhotoPlanner planner={planner} /> : <ClassicPlanner planner={planner} />}
      <DatePickerModal
        isVisible={planner.isDatePickerVisible}
        onConfirm={planner.handleDateConfirm}
        onCancel={planner.closeDatePicker}
        minimumDate={new Date()}
      />
    </Screen>
  )
}

const styles = StyleSheet.create((theme) => ({
  root: {
    backgroundColor: theme.colors.background,
  },
}))
