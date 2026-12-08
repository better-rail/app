import { View } from "react-native"
import Animated from "react-native-reanimated"
import { StyleSheet } from "react-native-unistyles"
import { Button, Text, StationCard, DummyInput, ChangeDirectionButton, ResetTimeButton } from "@/components"
import { spacing } from "@/theme"
import { translate } from "@/i18n"
import { ThemeBackground } from "@/components/theme-background/theme-background"
import { PlannerScreenHeader } from "./planner-screen-header"
import { FlingGestureWrapper } from "./planner-slider-wrapper"
import type { Planner } from "./use-planner"

/** The planner as a form: two station cards, the departure time and the search button */
export function ClassicPlanner({ planner }: { planner: Planner }) {
  const { origin, destination, originData, destinationData, stationSwap } = planner

  const renderCard = ({ type, style, onLayout }: typeof stationSwap.upper) => {
    const station = type === "origin" ? origin : destination
    const data = type === "origin" ? originData : destinationData
    return (
      <Animated.View testID={`planner-${type}-${station?.id ?? "empty"}`} style={style} onLayout={onLayout}>
        <StationCard
          testID={`planner-${type}-card`}
          name={data?.name}
          image={data?.image}
          style={{ marginBottom: spacing[4] }}
          onPress={() => planner.openStationPicker(type)}
        />
      </Animated.View>
    )
  }

  return (
    <>
      <ThemeBackground />
      <FlingGestureWrapper onFling={planner.onSwitchPress}>
        <View style={styles.contentWrapper}>
          <PlannerScreenHeader />

          <Text preset="header" tx="plan.title" style={styles.screenTitle} />

          <Text preset="fieldLabel" tx="plan.origin" style={{ marginBottom: spacing[1] }} />
          {renderCard(stationSwap.upper)}

          <View style={styles.changeDirectionWrapper}>
            <ChangeDirectionButton
              testID="switch-stations-button"
              onPress={planner.onSwitchPress}
              disabled={!origin || !destination}
            />
          </View>

          <Text preset="fieldLabel" tx="plan.destination" style={{ marginBottom: spacing[1] }} />
          {renderCard(stationSwap.lower)}

          <Text preset="fieldLabel" text={planner.dateTypeDisplayName} style={{ marginBottom: spacing[1] }} />

          <DummyInput
            placeholder={translate("plan.now")}
            value={planner.formattedDate}
            style={{ marginBottom: spacing[5] }}
            onPress={planner.openDatePicker}
            endSection={!planner.isNow && <ResetTimeButton onPress={planner.onDateReset} />}
          />

          <Button
            testID="find-routes-button"
            title={translate("plan.find")}
            onPress={planner.onGetRoutePress}
            disabled={!planner.canFindRoutes}
            onDisabledPress={planner.onDisabledFindPress}
          />
        </View>
      </FlingGestureWrapper>
    </>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  contentWrapper: {
    flex: 1,
    padding: theme.spacing[4],
    // The Screen wrapper already applies the top safe-area inset, so keep the top
    // padding flush to sit the header close to the status bar and reclaim screen space.
    paddingTop: 0,
  },
  screenTitle: {
    marginBottom: 3,
  },
  changeDirectionWrapper: {
    width: 65,
    height: 65,
    top: rt.screen.height > 730 ? -30 : -25,
    end: rt.screen.height > 730 ? 10 : 5,
    alignSelf: "flex-end",
    marginBottom: -60,
    zIndex: 10,
  },
}))
