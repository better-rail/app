import type { ReactNode } from "react"
import { View, StyleSheet } from "react-native"
import type { SplitGeometry } from "./split-geometry"

interface DiagonalSplitProps {
  geometry: SplitGeometry
  /** Fills the upper box; the diagonal clips its lower edge */
  upper: ReactNode
  /** Fills the lower box, under the upper one */
  lower: ReactNode
  seamColor?: string
}

/**
 * Two layers split by a slanted seam. The upper one sits in a rotated, clipping square whose bottom edge is
 * the seam, with its content rotated back upright. Plain views and transforms, so it needs no mask or SVG.
 */
export function DiagonalSplit({ geometry, upper, lower, seamColor = "#0b0b0c" }: DiagonalSplitProps) {
  const { upperBox, lowerBox } = geometry

  return (
    <View style={StyleSheet.absoluteFill} pointerEvents="none">
      <View style={[styles.box, { top: lowerBox.top, height: lowerBox.height }]}>{lower}</View>
      {/* Black behind the upper layer, so a photo fading out never shows the lower one through it */}
      <View style={[geometry.clip, styles.backstop]}>
        <View style={geometry.clipContent}>
          <View style={[styles.box, { top: upperBox.top, height: upperBox.height }]}>{upper}</View>
        </View>
      </View>
      <View style={[geometry.seam, { backgroundColor: seamColor }]} />
    </View>
  )
}

const styles = StyleSheet.create({
  box: {
    position: "absolute",
    left: 0,
    right: 0,
    overflow: "hidden",
  },
  backstop: {
    backgroundColor: "#000",
  },
})
