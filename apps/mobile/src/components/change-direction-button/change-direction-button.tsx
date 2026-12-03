import * as React from "react"
import { Image, ViewStyle, TouchableOpacity, TouchableOpacityProps, Platform, Pressable } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { translate } from "@/i18n"
import { GlassView } from "expo-glass-effect"
import { isLiquidGlassSupported, useGlassTint } from "@/utils/liquid-glass"

const upDownArrowIcon = require("../../../assets/up-down-arrow.png")

/** The button's diameter and icon size, which grow with the screen; callers use it to center the button on a point */
export function getChangeDirectionButtonSize(screenHeight: number) {
  if (screenHeight > 900) return { button: 75, icon: 37 }
  if (screenHeight > 730) return { button: 70, icon: 35 }
  return { button: 62.5, icon: 32.5 }
}

export interface ChangeDirectionButtonProps extends TouchableOpacityProps {
  /**
   * An optional style override useful for padding & margin.
   */
  buttonStyle?: ViewStyle
  /** "overlay" is a clear glass circle for sitting on top of photos */
  variant?: "filled" | "overlay"
}

/**
 * Describe your component here
 */
export function ChangeDirectionButton(props: ChangeDirectionButtonProps) {
  const { onPress, buttonStyle, variant = "filled", ...rest } = props
  const isOverlay = variant === "overlay"
  const glassTint = useGlassTint(isOverlay ? "transparent" : "secondary")

  if (isLiquidGlassSupported) {
    return (
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={translate("plan.switchStations")}
        accessibilityHint={translate("plan.switchStationsHint")}
        {...rest}
        onPress={onPress}
        style={buttonStyle}
      >
        <GlassView
          isInteractive
          glassEffectStyle={isOverlay ? "clear" : "regular"}
          style={isOverlay ? styles.overlayGlassContainer : styles.glassContainer}
          tintColor={glassTint}
        >
          <Image source={upDownArrowIcon} style={styles.arrowIcon} />
        </GlassView>
      </Pressable>
    )
  }

  return (
    <TouchableOpacity
      style={[isOverlay ? styles.overlayContainer : styles.container, buttonStyle]}
      activeOpacity={onPress ? 0.9 : 1}
      accessibilityRole="button"
      accessibilityLabel={translate("plan.switchStations")}
      accessibilityHint={translate("plan.switchStationsHint")}
      {...rest}
      onPress={onPress}
    >
      <Image source={upDownArrowIcon} style={styles.arrowIcon} />
    </TouchableOpacity>
  )
}

const styles = StyleSheet.create((theme, rt) => {
  const { button: buttonSize, icon: iconSize } = getChangeDirectionButtonSize(rt.screen.height)

  const shape = {
    width: buttonSize,
    height: buttonSize,
    justifyContent: "center",
    alignItems: "center",
    borderRadius: 50,
  } as const

  return {
    glassContainer: shape,
    overlayGlassContainer: shape,
    overlayContainer: {
      ...shape,
      backgroundColor: "rgba(0, 0, 0, 0.4)",
      borderWidth: 1,
      borderColor: "rgba(255, 255, 255, 0.45)",
    },
    container: {
      ...shape,
      backgroundColor: theme.colors.secondary,
      shadowOffset: { width: 0, height: 0.5 },
      shadowColor: theme.colors.palette.black,
      shadowRadius: 0.4,
      shadowOpacity: 0.5,
      elevation: 2,
    },
    arrowIcon: {
      width: Platform.select({ ios: iconSize, android: iconSize + 2.5 }),
      height: Platform.select({ ios: iconSize, android: iconSize + 2.5 }),
      tintColor: "#fff",
    },
  }
})
