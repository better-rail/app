import { describe, expect, test } from "bun:test"
import type { ShortcutItem } from "react-native-quick-actions-shortcuts"
import { getShortcutRoute } from "./shortcut-helpers"

const shortcut = (data: unknown) => ({ type: "favorite-1", title: "Favorite", data }) as unknown as ShortcutItem

describe("getShortcutRoute", () => {
  test("returns the favorite's stations", () => {
    expect(getShortcutRoute(shortcut({ originId: "3700", destinationId: "4600" }))).toEqual({
      originId: "3700",
      destinationId: "4600",
    })
  })

  test("returns null without a shortcut", () => {
    expect(getShortcutRoute(null)).toBeNull()
    expect(getShortcutRoute(undefined)).toBeNull()
  })

  test("returns null for a shortcut without data", () => {
    expect(getShortcutRoute(shortcut(null))).toBeNull()
    expect(getShortcutRoute(shortcut(undefined))).toBeNull()
  })

  test("returns null for missing or empty station ids", () => {
    expect(getShortcutRoute(shortcut({ originId: "3700" }))).toBeNull()
    expect(getShortcutRoute(shortcut({ destinationId: "4600" }))).toBeNull()
    expect(getShortcutRoute(shortcut({ originId: "", destinationId: "4600" }))).toBeNull()
    expect(getShortcutRoute(shortcut({ originId: 3700, destinationId: "4600" }))).toBeNull()
  })
})
