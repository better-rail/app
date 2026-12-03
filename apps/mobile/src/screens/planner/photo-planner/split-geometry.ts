import type { ViewStyle } from "react-native"

export interface SplitGeometry {
  width: number
  height: number
  /** How much higher the seam sits on the start side than on the end side */
  rise: number
  /** The seam's height at the horizontal middle */
  seamMid: number
  /** The rectangles each photo fills: the upper runs down to the seam's lowest point, the lower up to its highest */
  upperBox: { top: number; height: number }
  lowerBox: { top: number; height: number }
  /** The seam's angle, in radians */
  angle: number
  /** The dark gap between the two station panels */
  seamGap: number
  /**
   * The height of each station panel: a band whose edges run parallel to the seam. One edge is the seam,
   * the other lies past the screen's top or bottom edge, so the two panels are the same shape and trade places
   * by moving straight up or down `band + seamGap`.
   */
  band: number
  /** A panel's vertical center when it rests above or below the seam */
  panelCenter: (home: "upper" | "lower") => number
  /** The seam's y at a physical x (from the left edge) */
  seamY: (x: number) => number
  /** A square, rotated about the seam's middle, whose bottom edge is the seam; it clips the upper photo */
  clip: ViewStyle
  /** Undoes the clip's rotation, so its content lays out in screen coordinates */
  clipContent: ViewStyle
  /** The dark line along the seam */
  seam: ViewStyle
}

/**
 * The planner's diagonal split. The seam rises toward the start side, where the station names sit.
 * Every position here is symmetric about the horizontal middle, so RTL's left/right swap leaves it in place;
 * only the angle depends on the layout direction.
 */
export function computeSplitGeometry(
  width: number,
  height: number,
  rtl: boolean,
  { seamRatio = 0.5, seamThickness = 4 }: { seamRatio?: number; seamThickness?: number } = {},
): SplitGeometry {
  // A steep cut looks wrong on tablets and unfolded foldables, so cap the rise
  const rise = Math.min(width * 0.16, 72)
  // Transforms don't mirror in RTL: there the start side is the physical right
  const slope = (rtl ? -1 : 1) * (rise / width)
  const angle = Math.atan(slope)
  const seamMid = Math.round(height * seamRatio)
  const side = Math.ceil(2 * Math.hypot(width / 2, seamMid)) + 2

  const upperBox = { top: 0, height: seamMid + rise / 2 }
  const lowerTop = seamMid - rise / 2
  const lowerBox = { top: lowerTop, height: height - lowerTop }
  // Long enough that the outer edge clears the screen at both ends of the slant, whichever side of the seam it rests on
  const band = Math.max(seamMid, height - seamMid) + rise / 2 + 2

  return {
    width,
    height,
    rise,
    seamMid,
    upperBox,
    lowerBox,
    angle,
    seamGap: seamThickness,
    band,
    panelCenter: (home) => (home === "upper" ? seamMid - seamThickness / 2 - band / 2 : seamMid + seamThickness / 2 + band / 2),
    seamY: (x) => seamMid + (x - width / 2) * slope,
    clip: {
      position: "absolute",
      width: side,
      height: side,
      left: width / 2 - side / 2,
      top: seamMid - side,
      overflow: "hidden",
      transformOrigin: "50% 100%",
      transform: [{ rotate: `${angle}rad` }],
    },
    clipContent: {
      position: "absolute",
      width,
      height,
      left: side / 2 - width / 2,
      top: side - seamMid,
      transformOrigin: `${width / 2}px ${seamMid}px`,
      transform: [{ rotate: `${-angle}rad` }],
    },
    seam: {
      position: "absolute",
      width: side,
      height: seamThickness,
      left: width / 2 - side / 2,
      top: seamMid - seamThickness / 2,
      transform: [{ rotate: `${angle}rad` }],
    },
  }
}
