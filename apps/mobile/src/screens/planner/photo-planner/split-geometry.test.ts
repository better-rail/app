import { test, expect } from "bun:test"
import { computeSplitGeometry } from "./split-geometry"

test("the seam rises toward the start side", () => {
  const ltr = computeSplitGeometry(390, 844, false)
  expect(ltr.seamY(0)).toBeLessThan(ltr.seamY(390))

  const rtl = computeSplitGeometry(390, 844, true)
  expect(rtl.seamY(390)).toBeLessThan(rtl.seamY(0))
  expect(rtl.seamY(195)).toBe(rtl.seamMid)
})

test("the photo boxes cover their side of the seam at every x", () => {
  for (const [w, h] of [
    [320, 568],
    [390, 844],
    [440, 956],
    [884, 1104],
  ]) {
    const g = computeSplitGeometry(w, h, true)
    for (const x of [0, w / 2, w]) {
      expect(g.upperBox.top + g.upperBox.height).toBeGreaterThanOrEqual(g.seamY(x) - 0.001)
      expect(g.lowerBox.top).toBeLessThanOrEqual(g.seamY(x) + 0.001)
    }
    expect(g.lowerBox.top + g.lowerBox.height).toBe(h)
    // The rotated clip square reaches both top corners
    const side = g.clip.width as number
    expect(side / 2).toBeGreaterThanOrEqual(Math.hypot(w / 2, g.seamMid))
  }
})

test("each panel covers its side of the screen, so either can take the other's place", () => {
  for (const [w, h, ratio] of [
    [390, 844, 0.5],
    [375, 667, 0.46],
  ] as const) {
    const g = computeSplitGeometry(w, h, true, { seamRatio: ratio })
    const slant = g.rise / 2
    for (const home of ["upper", "lower"] as const) {
      const center = g.panelCenter(home)
      // The panel's top and bottom edges at their highest and lowest points
      const top = center - g.band / 2
      const bottom = center + g.band / 2
      if (home === "upper") expect(top + slant).toBeLessThanOrEqual(0)
      else expect(bottom - slant).toBeGreaterThanOrEqual(h)
    }
    // A swap moves a panel exactly onto the other's resting place
    expect(g.panelCenter("upper") + g.band + g.seamGap).toBeCloseTo(g.panelCenter("lower"))
  }
})

test("caps the slant on wide screens", () => {
  expect(computeSplitGeometry(884, 1104, false).rise).toBe(72)
})
