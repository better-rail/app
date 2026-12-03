import { View } from "react-native"
import Animated, { useAnimatedStyle, type SharedValue } from "react-native-reanimated"
import LinearGradient from "react-native-linear-gradient"
import { StyleSheet } from "react-native-unistyles"
import { Text } from "@/components"
import type { NormalizedStation } from "@/data/stations"
import { headingFontStyle, labelFontStyle } from "@/theme/theme-fonts"
import type { SplitGeometry } from "./split-geometry"
import { StationPhoto } from "./station-photo"
import { splitStationName } from "./split-station-name"

/** Where a station's name rests on each side of the seam, in screen coordinates */
export interface NamePlacement {
  /** The name's top edge while its panel rests above the seam */
  top: number
  /** The name's top edge while its panel rests below the seam; at most one panel-move below `top` */
  lowerTop: number
  /** The room kept for a title and one subtitle line, which the scrim behind the name spans */
  height: number
  start: number
  end: number
}

interface StationPanelProps {
  geometry: SplitGeometry
  /** The side of the seam the panel starts on; a swap moves it to the other side, and the next one back */
  home: "upper" | "lower"
  progress: SharedValue<number>
  station?: NormalizedStation
  name: NamePlacement
}

/**
 * One station's half of the planner: its photo and name in a band cut parallel to the seam. Like the classic
 * station cards, a swap glides the two panels past each other, each carrying its name. The one heading down
 * passes behind, shrinking a little, and the one heading up passes in front, so they read as two cards trading places.
 */
export function StationPanel({ geometry, home, progress, station, name }: StationPanelProps) {
  const { width, height, angle, band, seamGap, rise } = geometry
  const isUpper = home === "upper"
  const center = geometry.panelCenter(home)
  const shift = band + seamGap
  const direction = isUpper ? 1 : -1
  const midScale = isUpper ? 0.94 : 1.02

  // The clip is a long rectangle rotated to the seam's angle, so its edges run parallel to the seam
  const length = Math.ceil(2 * Math.hypot(width, height))
  const thickness = band * Math.cos(angle)

  const panelStyle = useAnimatedStyle(() => {
    const p = progress.value
    const arc = Math.sin(Math.PI * Math.min(Math.max(p, 0), 1))
    return {
      transform: [{ translateY: p * direction * shift }, { scale: 1 + (midScale - 1) * arc }, { rotate: `${angle}rad` }],
    }
  })

  // The name rides with its photo, trailing it a little: the two resting places are closer together than a panel-move,
  // so the name sits near the seam above it and still clears the bar below it
  const nameTop = isUpper ? name.top : name.lowerTop
  const lag = Math.max(0, shift - (name.lowerTop - name.top))
  const nameStyle = useAnimatedStyle(() => ({
    transform: [{ translateY: -direction * progress.value * lag }],
  }))
  const scrimReach = 60

  // The photo fills the band's bounding box, so it covers the panel wherever the slant runs
  const photoBox = { top: center - band / 2 - rise / 2, height: band + rise }

  return (
    <Animated.View
      pointerEvents="none"
      style={[
        styles.clip,
        { width: length, height: thickness, left: width / 2 - length / 2, top: center - thickness / 2 },
        panelStyle,
      ]}
    >
      {/* Rotated back upright around the clip's center, so the content lays out in screen coordinates */}
      <View
        style={{
          position: "absolute",
          width,
          height,
          left: length / 2 - width / 2,
          top: thickness / 2 - center,
          transformOrigin: `${width / 2}px ${center}px`,
          transform: [{ rotate: `${-angle}rad` }],
        }}
      >
        <View style={[styles.photoBox, photoBox]}>
          <StationPhoto stationId={station?.id} image={station?.image} />
        </View>

        <Animated.View style={[styles.fill, nameStyle]}>
          {/* Darkens the photo behind the name */}
          <LinearGradient
            style={[styles.nameScrim, { top: nameTop - scrimReach, height: name.height + scrimReach * 2 }]}
            colors={["rgba(0,0,0,0)", "rgba(0,0,0,0.45)", "rgba(0,0,0,0.45)", "rgba(0,0,0,0)"]}
            locations={[0, 0.35, 0.7, 1]}
          />

          <View style={[styles.name, { top: nameTop, start: name.start, end: name.end }]}>
            <StationName station={station} />
          </View>
        </Animated.View>
      </View>
    </Animated.View>
  )
}

function StationName({ station }: { station?: NormalizedStation }) {
  if (!station) {
    return (
      <Text
        tx="plan.selectStation"
        style={styles.emptyTitle}
        numberOfLines={1}
        adjustsFontSizeToFit
        maxFontSizeMultiplier={1.2}
      />
    )
  }

  const { title, subtitle } = splitStationName(station.name)
  return (
    <>
      <Text
        text={title}
        style={styles.title}
        numberOfLines={1}
        adjustsFontSizeToFit
        minimumFontScale={0.5}
        maxFontSizeMultiplier={1.2}
      />
      {subtitle && <Text text={subtitle} style={styles.subtitle} numberOfLines={2} maxFontSizeMultiplier={1.3} />}
    </>
  )
}

export const titleSize = (screenHeight: number) => {
  if (screenHeight > 900) return 64
  if (screenHeight > 780) return 58
  if (screenHeight > 700) return 50
  return 44
}

const textShadow = {
  textShadowColor: "rgba(0, 0, 0, 0.45)",
  textShadowOffset: { width: 0, height: 1 },
  textShadowRadius: 6,
} as const

const styles = StyleSheet.create((theme, rt) => ({
  clip: {
    position: "absolute",
    overflow: "hidden",
  },
  fill: {
    ...StyleSheet.absoluteFillObject,
  },
  photoBox: {
    position: "absolute",
    left: 0,
    right: 0,
    overflow: "hidden",
  },
  name: {
    position: "absolute",
    alignItems: "flex-start",
  },
  nameScrim: {
    position: "absolute",
    left: 0,
    right: 0,
  },
  title: {
    color: "#ffffff",
    ...headingFontStyle(theme, titleSize(rt.screen.height), "900"),
    textAlign: "left",
    ...textShadow,
  },
  emptyTitle: {
    color: "#ffffff",
    ...headingFontStyle(theme, Math.round(titleSize(rt.screen.height) * 0.62), "800"),
    textAlign: "left",
    ...textShadow,
  },
  subtitle: {
    color: "rgba(255, 255, 255, 0.92)",
    ...labelFontStyle(theme, 22, "500"),
    // Heebo's line box leaves room below the large title's baseline; pull the subtitle up into it
    marginTop: -Math.round(titleSize(rt.screen.height) * 0.2),
    textAlign: "left",
    ...textShadow,
  },
}))
