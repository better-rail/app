import React from "react"
import { Image, View, ViewStyle, ImageStyle, TouchableHighlight, TouchableHighlightProps, Platform, Switch } from "react-native"
import { StyleSheet, useUnistyles } from "react-native-unistyles"
import { Text } from "@/components"
import { isRTL } from "@/i18n"
import { color, spacing } from "@/theme"
import { isLiquidGlassSupported } from "@/utils/liquid-glass"
import { settingsBorderRadius } from "@/screens/settings/settings-styles"
import { labelFontStyle } from "@/theme/theme-fonts"

const chevronIcon = require("../../../../assets/chevron.png")
const checkmarkIcon = require("../../../../assets/checkmark.png")
const externalLinkIcon = require("../../../../assets/external-link.png")

/**
 * Plain (non-Unistyles) style kept because it's exported and shared cross-file
 * (e.g. the paywall features box layers it inside a style array).
 */
export const CHEVRON_ICON: ImageStyle = {
  width: 8,
  height: 16,
  marginEnd: spacing[2],
  tintColor: color.dim,
  opacity: 0.6,
  transform: isRTL ? undefined : [{ rotate: "180deg" }],
}

type SettingBoxSharedProps = Omit<TouchableHighlightProps, "onPress"> & {
  title: string
  icon?: string
  first?: boolean
  last?: boolean
  checkmark?: boolean
  chevron?: boolean
  externalLink?: boolean
  /** Shown at the row's end, before the checkmark */
  accessory?: React.ReactNode
}

type ToggleSettingBoxProps = SettingBoxSharedProps & {
  toggle: true
  onToggle: (value: boolean) => void
  toggleValue: boolean
  onPress?: never
}

type ActionSettingBoxProps = SettingBoxSharedProps & {
  toggle?: false
  onToggle?: never
  toggleValue?: never
  onPress?: TouchableHighlightProps["onPress"]
}

export type SettingBoxProps = ToggleSettingBoxProps | ActionSettingBoxProps

export const SettingBox = function SettingBox(props: SettingBoxProps) {
  const { theme, rt } = useUnistyles()
  const { title, icon, first, last, externalLink, chevron, checkmark, accessory, onPress, toggle, style, testID } = props
  const handlePress = toggle ? () => props.onToggle(!props.toggleValue) : onPress
  const statefulTestID = testID
    ? `${testID}${toggle ? (props.toggleValue ? "-on" : "-off") : checkmark ? "-selected" : ""}`
    : undefined
  let boxStyle: ViewStyle = {}

  if (!first && Platform.OS === "ios") {
    boxStyle = {
      borderTopColor: rt.themeName === "dark" ? theme.colors.inputPlaceholderBackground : theme.colors.background,
      borderTopWidth: 1,
    }
  }

  if (first) {
    boxStyle = { borderTopLeftRadius: settingsBorderRadius, borderTopRightRadius: settingsBorderRadius, ...boxStyle }
  }

  if (last) {
    boxStyle = { borderBottomLeftRadius: settingsBorderRadius, borderBottomRightRadius: settingsBorderRadius, ...boxStyle }
  }

  return (
    <TouchableHighlight
      testID={statefulTestID}
      underlayColor={theme.colors.inputPlaceholderBackground}
      onPress={handlePress}
      style={[styles.settingsBoxBase, boxStyle, style]}
      accessibilityRole={toggle ? "switch" : "button"}
      accessibilityState={toggle ? { checked: !!props.toggleValue } : checkmark ? { selected: true } : undefined}
      accessibilityValue={props.accessibilityValue}
    >
      <View style={styles.settingsBoxWrapper}>
        <View style={styles.settingsBoxDetails}>
          {icon && <Text style={styles.icon}>{icon}</Text>}
          <Text style={styles.settingsBoxTitle}>{title}</Text>
        </View>

        {accessory && <View style={styles.accessory}>{accessory}</View>}
        {externalLink && <Image style={styles.externalLinkIcon} source={externalLinkIcon} />}
        {chevron && <Image style={CHEVRON_ICON} source={chevronIcon} />}
        {checkmark && <Image style={styles.checkmarkIcon} source={checkmarkIcon} />}
        {toggle && <Switch value={props.toggleValue} onValueChange={props.onToggle} style={styles.switch} />}
      </View>
    </TouchableHighlight>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  settingsBoxBase: {
    flexDirection: "row",
    paddingVertical: 16,
    paddingHorizontal: 12,
  },
  settingsBoxWrapper: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
    flex: 1,
  },
  settingsBoxDetails: {
    flexDirection: "row",
    alignItems: "center",
    // A long title wraps instead of pushing the switch or chevron off the row.
    flexShrink: 1,
    marginEnd: theme.spacing[2],
  },
  settingsBoxTitle: { marginStart: theme.spacing[2], ...labelFontStyle(theme, 16.5, "400") },
  icon: { fontSize: 18 },
  // Keeps it next to the checkmark rather than centered in the row
  accessory: { marginStart: "auto" },
  checkmarkIcon: {
    width: 19.5,
    height: 19.5,
    marginEnd: theme.spacing[1],
    tintColor: theme.colors.accentText,
  },
  externalLinkIcon: {
    width: 19.5,
    height: 19.5,
    marginEnd: theme.spacing[1],
    tintColor: theme.colors.dim,
    opacity: 0.45,
    transform: rt.rtl ? undefined : [{ rotate: "90deg" }],
  },
  switch: {
    marginEnd: isLiquidGlassSupported ? theme.spacing[4] : 0,
  },
}))
