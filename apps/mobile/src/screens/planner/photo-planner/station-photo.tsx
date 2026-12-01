import { Image, View, type ImageSourcePropType } from "react-native"
import Animated, { FadeIn, useAnimatedStyle, type SharedValue } from "react-native-reanimated"
import type { SplitGeometry } from "./split-geometry"
import LinearGradient from "react-native-linear-gradient"
import { StyleSheet } from "react-native-unistyles"

const STATION_GLYPH = require("../../../../assets/railway-station.png")

interface StationPhotoProps {
  stationId?: string
  image?: ImageSourcePropType
}

/** A station's photo filling its box, or a dusk gradient for stations without one (and before one is picked) */
export function StationPhoto({ stationId, image }: StationPhotoProps) {
  return (
    // Keyed by station, so picking another station fades its photo in
    <Animated.View key={stationId ?? "empty"} entering={FadeIn.duration(220)} style={styles.fill}>
      {image ? (
        <Image source={image} style={styles.fill} resizeMode="cover" fadeDuration={0} />
      ) : (
        <View style={styles.fill}>
          <LinearGradient style={styles.fill} colors={["#4a5b85", "#232a40"]} />
          <Image source={STATION_GLYPH} style={styles.glyph} />
        </View>
      )}
      <View style={[styles.fill, styles.dim]} />
    </Animated.View>
  )
}

interface SwapBackdropProps {
  geometry: SplitGeometry
  progress: SharedValue<number>
  upperHome?: ImageSourcePropType
  lowerHome?: ImageSourcePropType
}

/**
 * What shows behind the panels while they glide: each half of the screen holds a dark, blurred copy of the photo
 * arriving there, so the gaps the panels open read as shadow rather than a hole. Only the seam shows it at rest.
 */
export function SwapBackdrop({ geometry, progress, upperHome, lowerHome }: SwapBackdropProps) {
  // The station that started above the seam is leaving the upper half and arriving in the lower one
  const leavingStyle = useAnimatedStyle(() => ({ opacity: 1 - Math.min(Math.max(progress.value, 0), 1) }))
  const arrivingStyle = useAnimatedStyle(() => ({ opacity: Math.min(Math.max(progress.value, 0), 1) }))

  const half = (top: number, height: number, from?: ImageSourcePropType, to?: ImageSourcePropType) => (
    <View style={[styles.half, { top, height }]}>
      {from && <Animated.Image source={from} blurRadius={24} resizeMode="cover" style={[styles.fill, leavingStyle]} />}
      {to && <Animated.Image source={to} blurRadius={24} resizeMode="cover" style={[styles.fill, arrivingStyle]} />}
      <View style={[styles.fill, styles.backdropDim]} />
    </View>
  )

  return (
    <View style={[styles.fill, styles.backdrop]} pointerEvents="none">
      {half(0, geometry.seamMid, upperHome, lowerHome)}
      {half(geometry.seamMid, geometry.height - geometry.seamMid, lowerHome, upperHome)}
    </View>
  )
}

/** Darkens the screen's top and bottom edges, under the header icons and the bar */
export function EdgeScrims() {
  return (
    <>
      <LinearGradient style={[styles.edge, styles.topEdge]} colors={["rgba(0,0,0,0.5)", "rgba(0,0,0,0)"]} pointerEvents="none" />
      <LinearGradient
        style={[styles.edge, styles.bottomEdge]}
        colors={["rgba(0,0,0,0)", "rgba(0,0,0,0.65)"]}
        pointerEvents="none"
      />
    </>
  )
}

const styles = StyleSheet.create((_theme, rt) => ({
  fill: {
    ...StyleSheet.absoluteFillObject,
    width: "100%",
    height: "100%",
  },
  glyph: {
    position: "absolute",
    alignSelf: "center",
    top: "38%",
    width: 72,
    height: 72,
    tintColor: "#ffffff",
    opacity: 0.12,
  },
  // The photos are bright daylight shots; take the glare off in dark mode
  dim: {
    backgroundColor: rt.themeName === "dark" ? "rgba(0, 0, 0, 0.22)" : "transparent",
  },
  backdrop: {
    backgroundColor: "#000",
  },
  half: {
    position: "absolute",
    left: 0,
    right: 0,
    overflow: "hidden",
  },
  backdropDim: {
    backgroundColor: "rgba(0, 0, 0, 0.55)",
  },
  edge: {
    position: "absolute",
    left: 0,
    right: 0,
  },
  topEdge: {
    top: 0,
    height: "22%",
  },
  bottomEdge: {
    bottom: 0,
    height: "28%",
  },
}))
