import { test, expect } from "bun:test"
import { dismissedDate, openingDate } from "./date-picker-draft"

const now = new Date("2026-12-13T10:07:42+02:00")
const planned = new Date("2026-12-14T08:00:00+02:00")

test("the picker opens on a planned time still ahead, and on now once it has passed", () => {
  expect(openingDate(planned, now)).toBe(planned)
  expect(openingDate(new Date("2026-12-13T09:00:00+02:00"), now)).toBe(now)
})

test("Back keeps a date the rider moved", () => {
  expect(dismissedDate(now, planned, true)).toBe(planned)
})

test("Back leaves the planned time alone when the wheel was not moved", () => {
  // The wheel can report its own rounding to the 15-minute step without a touch
  expect(dismissedDate(now, new Date("2026-12-13T10:15:00+02:00"), false)).toBeUndefined()
  expect(dismissedDate(planned, new Date(planned), true)).toBeUndefined()
})
