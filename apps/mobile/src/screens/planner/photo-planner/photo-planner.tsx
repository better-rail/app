import { useState } from "react"
import { Image, Pressable, View, useWindowDimensions, type GestureResponderEvent, type LayoutChangeEvent } from "react-native"
import { StyleSheet, useUnistyles } from "react-native-unistyles"
import { GlassView } from "expo-glass-effect"
import { Text, ChangeDirectionButton, ResetTimeButton } from "@/components"
import { getChangeDirectionButtonSize } from "@/components/change-direction-button/change-direction-button"
import { translate, type TxKeyPath } from "@/i18n"
import { labelFontStyle, buttonFontStyle } from "@/theme/theme-fonts"
import { isLiquidGlassSupported } from "@/utils/liquid-glass"
import { PlannerScreenHeader } from "../planner-screen-header"
import { FlingGestureWrapper } from "../planner-slider-wrapper"
import type { Planner, StationSlot } from "../use-planner"
import { computeSplitGeometry } from "./split-geometry"
import { EdgeScrims, SwapBackdrop } from "./station-photo"
import { StationPanel, titleSize, type NamePlacement } from "./station-panel"

const CLOCK_ICON = require("../../../../assets/clock-ios.png")
const ARROW_ICON = require("../../../../assets/arrow-left.png")

// Where the swap button sits along the seam, measured from the end edge
const SWAP_BUTTON_INSET = 0.2
const NAME_INSET = 20
// The room between the upper name's block and the seam
const NAME_SEAM_GAP = 24
// The bar's height in a row and stacked (time above the button)
const BAR_HEIGHT = { row: 76, stacked: 140 }

/**
 * The planner as two full-bleed station photos split on a diagonal: origin above, destination below.
 * A swap glides the two station panels past each other, like the classic planner's cards (see StationPanel).
 */
export function PhotoPlanner({ planner }: { planner: Planner }) {
  const { rt } = useUnistyles()
  const window = useWindowDimensions()
  const [size, setSize] = useState({ width: window.width, height: window.height })
  // Short screens move the seam up to leave the destination name room above the bar
  const geometry = computeSplitGeometry(size.width, size.height, rt.rtl, { seamRatio: size.height < 700 ? 0.46 : 0.5 })
  const { stationSwap } = planner

  const onLayout = (e: LayoutChangeEvent) => {
    const { width, height } = e.nativeEvent.layout
    if (width !== size.width || height !== size.height) setSize({ width, height })
  }

  // Each panel keeps its station through swaps, as the classic cards do: `upper` is the panel that started above the seam
  const dataFor = (type: StationSlot) => (type === "origin" ? planner.originData : planner.destinationData)
  const upperHomeStation = dataFor(stationSwap.upper.type)
  const lowerHomeStation = dataFor(stationSwap.lower.type)

  // The two tap areas split at the seam's middle; a tap in the slanted strip goes to the side of the seam it landed on.
  // Accessibility and keyboard activation carry no coordinates, so they keep the area's own slot.
  const onSlotPress = (slot: StationSlot, areaTop: number) => (e: GestureResponderEvent) => {
    const { locationX, locationY } = e.nativeEvent
    if (!Number.isFinite(locationX) || !Number.isFinite(locationY)) return planner.openStationPicker(slot)
    planner.openStationPicker(areaTop + locationY < geometry.seamY(locationX) ? "origin" : "destination")
  }

  const swapCenterX = rt.rtl ? size.width * SWAP_BUTTON_INSET : size.width * (1 - SWAP_BUTTON_INSET)
  const swapSize = getChangeDirectionButtonSize(rt.screen.height).button
  const swapEnd = size.width * SWAP_BUTTON_INSET - swapSize / 2
  const swapTop = geometry.seamY(swapCenterX) - swapSize / 2

  // Below the seam the name sits just above the bar; above it, a little above the seam where the slant is highest.
  // The upper one never sits higher than a panel-move above the lower one, so a name never outruns its photo.
  const nameHeight = Math.round(titleSize(rt.screen.height) * 1.27 + 32)
  const barTop = size.height - rt.insets.bottom - 12 - (isBarStacked(rt) ? BAR_HEIGHT.stacked : BAR_HEIGHT.row)
  const headerBottom = rt.insets.top + 52
  const lowerTop = barTop - 16 - nameHeight
  const seamTopUnderName = Math.min(geometry.seamY(NAME_INSET), geometry.seamY(size.width - NAME_INSET))
  const name: NamePlacement = {
    top: Math.max(
      headerBottom + 12,
      lowerTop - (geometry.band + geometry.seamGap),
      seamTopUnderName - NAME_SEAM_GAP - nameHeight,
    ),
    lowerTop,
    height: nameHeight,
    start: NAME_INSET,
    end: NAME_INSET,
  }

  const originName = planner.originData?.name
  const destinationName = planner.destinationData?.name
  const slotLabel = (tx: TxKeyPath, name?: string) => `${translate(tx)}: ${name ?? translate("plan.selectStation")}`

  return (
    <FlingGestureWrapper onFling={planner.onSwitchPress} scrollable={false}>
      <View style={styles.root} onLayout={onLayout}>
        {/* The dark backdrop shows through the gap between the panels as the seam, and fills in behind them mid-swap */}
        <View style={styles.fill} importantForAccessibility="no-hide-descendants" accessibilityElementsHidden>
          <SwapBackdrop
            geometry={geometry}
            progress={stationSwap.progress}
            upperHome={upperHomeStation?.image}
            lowerHome={lowerHomeStation?.image}
          />
          <StationPanel geometry={geometry} home="upper" progress={stationSwap.progress} station={upperHomeStation} name={name} />
          {/* Rendered second, so it passes in front, as the classic lower card does */}
          <StationPanel geometry={geometry} home="lower" progress={stationSwap.progress} station={lowerHomeStation} name={name} />
          <EdgeScrims />
        </View>

        {/* The wrappers carry the station ids the e2e flows look for, the areas the taps and screen-reader labels */}
        <View
          testID={`planner-origin-${planner.origin?.id ?? "empty"}`}
          style={[styles.slotArea, { top: 0, height: geometry.seamMid }]}
        >
          <Pressable
            testID="planner-origin-card"
            style={styles.fill}
            onPress={onSlotPress("origin", 0)}
            accessibilityRole="button"
            accessibilityLabel={slotLabel("plan.origin", originName)}
          />
        </View>
        <View
          testID={`planner-destination-${planner.destination?.id ?? "empty"}`}
          style={[styles.slotArea, { top: geometry.seamMid, bottom: 0 }]}
        >
          <Pressable
            testID="planner-destination-card"
            style={styles.fill}
            onPress={onSlotPress("destination", geometry.seamMid)}
            accessibilityRole="button"
            accessibilityLabel={slotLabel("plan.destination", destinationName)}
          />
        </View>

        <View style={[styles.swapButton, { top: swapTop, end: swapEnd }]}>
          <ChangeDirectionButton
            testID="switch-stations-button"
            variant="overlay"
            onPress={planner.onSwitchPress}
            disabled={!planner.origin || !planner.destination}
          />
        </View>

        <View style={styles.header}>
          <PlannerScreenHeader variant="photos" />
        </View>

        <PlannerBar planner={planner} />
      </View>
    </FlingGestureWrapper>
  )
}

/** The glass bar along the bottom: the departure time and the search button */
function PlannerBar({ planner }: { planner: Planner }) {
  const { rt } = useUnistyles()
  const stacked = isBarStacked(rt)

  const content = (
    <>
      <Pressable
        testID="planner-date-button"
        style={styles.timeSide}
        onPress={planner.openDatePicker}
        accessibilityRole="button"
        accessibilityLabel={`${planner.dateTypeDisplayName}: ${planner.formattedDate}`}
      >
        <Image source={CLOCK_ICON} style={styles.clockIcon} />
        <View style={styles.timeText}>
          <Text text={planner.dateTypeDisplayName} style={styles.timeLabel} numberOfLines={1} maxFontSizeMultiplier={1.3} />
          <Text text={planner.formattedDate} style={styles.timeValue} numberOfLines={1} maxFontSizeMultiplier={1.3} />
        </View>
      </Pressable>
      {!planner.isNow && <ResetTimeButton onPress={planner.onDateReset} tintColor="#ffffff" />}

      <Pressable
        testID="find-routes-button"
        style={({ pressed }) => [
          styles.findButton,
          stacked && styles.findButtonStacked,
          !planner.canFindRoutes && styles.findButtonDisabled,
          pressed && styles.findButtonPressed,
        ]}
        onPress={planner.canFindRoutes ? planner.onGetRoutePress : planner.onDisabledFindPress}
        accessibilityRole="button"
        accessibilityState={{ disabled: !planner.canFindRoutes }}
      >
        <Text tx="plan.find" style={styles.findText} numberOfLines={1} maxFontSizeMultiplier={1.3} />
        <Image source={ARROW_ICON} style={styles.findArrow} />
      </Pressable>
    </>
  )

  const barStyle = [styles.bar, stacked && styles.barStacked]
  return (
    <View style={styles.barPosition}>
      {isLiquidGlassSupported ? (
        <GlassView glassEffectStyle="regular" tintColor="rgba(20, 16, 12, 0.35)" style={barStyle}>
          {content}
        </GlassView>
      ) : (
        <View style={[barStyle, styles.barFallback]}>{content}</View>
      )}
    </View>
  )
}

/** Stack the bar's two halves when they can't share a row */
const isBarStacked = (rt: { fontScale: number; screen: { width: number } }) => rt.fontScale > 1.3 || rt.screen.width < 340

const styles = StyleSheet.create((theme, rt) => ({
  root: {
    flex: 1,
    backgroundColor: "#000",
  },
  fill: {
    ...StyleSheet.absoluteFillObject,
  },
  slotArea: {
    position: "absolute",
    left: 0,
    right: 0,
  },
  header: {
    position: "absolute",
    top: 0,
    start: 0,
    end: 0,
    paddingTop: rt.insets.top,
    paddingHorizontal: theme.spacing[4],
  },
  swapButton: {
    position: "absolute",
    width: getChangeDirectionButtonSize(rt.screen.height).button,
    height: getChangeDirectionButtonSize(rt.screen.height).button,
  },
  barPosition: {
    position: "absolute",
    start: theme.spacing[4],
    end: theme.spacing[4],
    bottom: rt.insets.bottom + theme.spacing[3],
  },
  bar: {
    flexDirection: "row",
    alignItems: "center",
    gap: theme.spacing[2],
    padding: theme.spacing[2],
    paddingStart: theme.spacing[4],
    borderRadius: 40,
    borderCurve: "continuous",
    overflow: "hidden",
  },
  barStacked: {
    flexDirection: "column",
    alignItems: "stretch",
    paddingStart: theme.spacing[2],
    borderRadius: 28,
  },
  barFallback: {
    backgroundColor: "rgba(20, 16, 12, 0.6)",
    borderWidth: StyleSheet.hairlineWidth,
    borderColor: "rgba(255, 255, 255, 0.3)",
  },
  timeSide: {
    flex: 1,
    flexDirection: "row",
    alignItems: "center",
    gap: theme.spacing[3],
    minHeight: 48,
    paddingHorizontal: theme.spacing[1],
  },
  clockIcon: {
    width: 26,
    height: 26,
    tintColor: "#ffffff",
  },
  timeText: {
    flex: 1,
  },
  timeLabel: {
    color: "rgba(255, 255, 255, 0.75)",
    ...labelFontStyle(theme, 13, "500"),
  },
  timeValue: {
    color: "#ffffff",
    ...labelFontStyle(theme, 18, "700"),
  },
  findButton: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "center",
    gap: theme.spacing[2],
    minHeight: 60,
    paddingHorizontal: theme.spacing[5],
    borderRadius: 32,
    borderCurve: "continuous",
    backgroundColor: "#ffffff",
  },
  findButtonStacked: {
    minHeight: 54,
  },
  findButtonDisabled: {
    opacity: 0.55,
  },
  findButtonPressed: {
    opacity: 0.85,
    transform: [{ scale: 0.97 }],
  },
  findText: {
    color: "#111111",
    ...buttonFontStyle(theme, 18, "700"),
  },
  // The icon points left, which is forward in RTL
  findArrow: {
    width: 20,
    height: 20,
    tintColor: theme.colors.link,
    transform: rt.rtl ? undefined : [{ scaleX: -1 }],
  },
}))
