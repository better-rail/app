import React from "react"
import { Platform, View } from "react-native"
import Animated, { Easing, SlideInDown } from "react-native-reanimated"
import { StyleSheet } from "react-native-unistyles"
import { Stack } from "expo-router"
import { GlassView } from "expo-glass-effect"
import { isLiquidGlassSupported } from "@/utils/liquid-glass"
import { Text } from "@/components"
import { format } from "date-fns"
import { dateFnsLocalization, translate } from "@/i18n"
import type { ResultType } from "@/models/train-routes/search-routes"

export type WarningType = Exclude<ResultType, "normal">

// Slides up from the bottom once per warning; Reanimated skips it under Reduce Motion
const bannerEntering = SlideInDown.duration(350).easing(Easing.out(Easing.cubic))

export interface RouteListModalProps {
  requestedTime: number
  routesDate: number
  warningType: WarningType
}

export function RouteListWarning({ requestedTime, routesDate, warningType }: RouteListModalProps) {
  const useNativeToolbar = Platform.OS === "ios" && isLiquidGlassSupported
  const formattedRequestedDate = format(requestedTime, "eeee, dd/MM/yyyy", { locale: dateFnsLocalization })
  const formattedRoutesDate = format(routesDate, "eeee, dd/MM/yyyy", { locale: dateFnsLocalization })
  const title =
    (warningType === "different-hour"
      ? translate("modals.noTrainsFoundForHour")
      : translate("modals.noTrainsFoundForRequestedDate", { date: formattedRequestedDate })) ?? ""
  const message =
    (warningType === "different-hour"
      ? translate("modals.foundTrainsAtHour")
      : translate("modals.showingTrainsForDate", { date: formattedRoutesDate })) ?? ""

  const warningContent = (
    <>
      <Text preset="bold" text={title} style={useNativeToolbar ? styles.glassText : styles.warningText} />
      <Text text={message} style={useNativeToolbar ? styles.glassText : styles.warningText} />
    </>
  )

  // Static: the glass panel lives in a UIKit toolbar item, which lays it out outside Reanimated's reach
  return useNativeToolbar ? (
    <Stack.Toolbar>
      <Stack.Toolbar.View hidesSharedBackground>
        <GlassView style={styles.toolbarContent} tintColor="rgba(255, 159, 10, 0.55)">
          <View testID="route-list-warning" accessible accessibilityRole="alert" accessibilityLabel={`${title}. ${message}`}>
            {warningContent}
          </View>
        </GlassView>
      </Stack.Toolbar.View>
    </Stack.Toolbar>
  ) : (
    <Animated.View testID="route-list-warning" accessibilityRole="alert" entering={bannerEntering} style={styles.banner}>
      {warningContent}
    </Animated.View>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  toolbarContent: {
    // The native toolbar host needs an explicit width for its custom content.
    width: rt.screen.width - 32,
    minHeight: 64,
    justifyContent: "center",
    paddingHorizontal: 18,
    paddingVertical: 12,
    borderRadius: 24,
  },
  glassText: {
    color: theme.colors.text,
    fontSize: 14,
  },
  banner: {
    backgroundColor: "#FFF0C2",
    borderTopColor: "#D4A029",
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingHorizontal: theme.spacing[4],
    paddingTop: theme.spacing[3],
    paddingBottom: Math.max(rt.insets.bottom, theme.spacing[3]),
  },
  warningText: {
    color: "#4D3400",
    fontSize: 14,
  },
}))
