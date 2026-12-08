import { Image, Pressable, View } from "react-native"
import { StyleSheet, useUnistyles } from "react-native-unistyles"
import { stationImages } from "@better-rail/stations/images"
import { Text } from "@/components"
import { translate, type TxKeyPath } from "@/i18n"
import { labelFontStyle } from "@/theme/theme-fonts"
import { plannerStyles, type PlannerStyle } from "@/models/settings/settings"
import { computeSplitGeometry } from "@/screens/planner/photo-planner/split-geometry"
import { DiagonalSplit } from "@/screens/planner/photo-planner/diagonal-split"

const labels: Record<PlannerStyle, TxKeyPath> = {
  classic: "settings.plannerStyleClassic",
  photos: "settings.plannerStylePhotos",
}

const THUMB_WIDTH = 66
const THUMB_HEIGHT = 112

const upperPhoto = stationImages["tlv-center"]
const lowerPhoto = stationImages["hof-hakarmel"]

interface PlannerStylePickerProps {
  value: PlannerStyle
  onChange: (value: PlannerStyle) => void
}

/** The planner layouts as two phone-shaped thumbnails */
export function PlannerStylePicker({ value, onChange }: PlannerStylePickerProps) {
  return (
    <View accessibilityRole="radiogroup" testID="planner-style-picker" style={styles.row}>
      {plannerStyles.map((id) => {
        const selected = id === value
        return (
          <Pressable
            key={id}
            style={styles.option}
            onPress={() => onChange(id)}
            accessibilityRole="radio"
            accessibilityState={{ checked: selected }}
            accessibilityLabel={translate(labels[id]) ?? ""}
            testID={`planner-style-${id}`}
          >
            <View style={[styles.ring, selected && styles.ringSelected]}>
              {id === "photos" ? <PhotosThumbnail /> : <ClassicThumbnail />}
            </View>
            <Text style={[styles.label, selected && styles.selectedLabel]} tx={labels[id]} numberOfLines={1} />
          </Pressable>
        )
      })}
    </View>
  )
}

function ClassicThumbnail() {
  return (
    <View style={[styles.thumb, styles.classicThumb]}>
      <Image source={upperPhoto} style={styles.classicCard} />
      <Image source={lowerPhoto} style={styles.classicCard} />
      <View style={styles.classicInput} />
      <View style={styles.classicButton} />
    </View>
  )
}

function PhotosThumbnail() {
  const { rt } = useUnistyles()
  const geometry = computeSplitGeometry(THUMB_WIDTH, THUMB_HEIGHT, rt.rtl, { seamThickness: 1.5 })
  return (
    <View style={styles.thumb}>
      <DiagonalSplit
        geometry={geometry}
        upper={<Image source={upperPhoto} style={styles.fill} resizeMode="cover" />}
        lower={<Image source={lowerPhoto} style={styles.fill} resizeMode="cover" />}
      />
      <View style={styles.photosBar}>
        <View style={styles.photosButton} />
      </View>
    </View>
  )
}

const styles = StyleSheet.create((theme) => ({
  row: {
    flexDirection: "row",
    justifyContent: "center",
    gap: theme.spacing[6],
    paddingTop: theme.spacing[3],
    paddingBottom: theme.spacing[3],
  },
  option: {
    alignItems: "center",
    gap: theme.spacing[2],
  },
  ring: {
    padding: 3,
    borderRadius: 18,
    borderCurve: "continuous",
    borderWidth: 2.5,
    borderColor: "transparent",
  },
  ringSelected: {
    borderColor: theme.colors.primary,
  },
  thumb: {
    width: THUMB_WIDTH,
    height: THUMB_HEIGHT,
    borderRadius: 12,
    borderCurve: "continuous",
    overflow: "hidden",
    backgroundColor: "#000",
  },
  fill: {
    width: "100%",
    height: "100%",
  },
  classicThumb: {
    backgroundColor: theme.colors.background,
    padding: 6,
    paddingTop: 14,
    gap: 4,
    borderWidth: StyleSheet.hairlineWidth,
    borderColor: theme.colors.separator,
  },
  classicCard: {
    width: "100%",
    height: 28,
    borderRadius: 4,
  },
  classicInput: {
    height: 10,
    marginTop: 2,
    borderRadius: 3,
    backgroundColor: theme.colors.inputBackground,
  },
  classicButton: {
    height: 12,
    marginTop: 2,
    borderRadius: 6,
    backgroundColor: theme.colors.primary,
  },
  photosBar: {
    position: "absolute",
    start: 5,
    end: 5,
    bottom: 6,
    height: 14,
    padding: 2,
    borderRadius: 7,
    backgroundColor: "rgba(20, 16, 12, 0.6)",
    alignItems: "flex-end",
  },
  photosButton: {
    width: 26,
    height: "100%",
    borderRadius: 5,
    backgroundColor: "#ffffff",
  },
  label: {
    ...labelFontStyle(theme, 13),
    color: theme.colors.label,
  },
  selectedLabel: {
    color: theme.colors.text,
    ...labelFontStyle(theme, 13, "600"),
  },
}))
