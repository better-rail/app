import { describe, expect, test } from "bun:test"
import { alarmSoundPreviewReducer as reduce, type AlarmSoundPreview } from "./alarm-sound-preview"

const playing = (sound: "road" | "wedding", id: number): AlarmSoundPreview => ({ sound, id, playing: true })

describe("alarm sound preview", () => {
  test("shows as playing only once the device says it started", () => {
    const requested = reduce(null, { type: "play", sound: "road", id: 1 })
    expect(requested).toEqual({ sound: "road", id: 1, playing: false })
    expect(reduce(requested, { type: "started", id: 1, isPlaying: true })).toEqual(playing("road", 1))
  })

  test("clears when the sound can't play", () => {
    const requested = reduce(null, { type: "play", sound: "road", id: 1 })
    expect(reduce(requested, { type: "started", id: 1, isPlaying: false })).toBeNull()
  })

  test("clears when the preview ends", () => {
    expect(reduce(playing("road", 1), { type: "ended", id: 1 })).toBeNull()
    expect(reduce(playing("road", 1), { type: "stop" })).toBeNull()
  })

  test("ignores the end of a preview it replaced", () => {
    const replaced = reduce(playing("road", 1), { type: "play", sound: "wedding", id: 2 })
    const started = reduce(replaced, { type: "started", id: 2, isPlaying: true })
    expect(reduce(started, { type: "ended", id: 1 })).toEqual(playing("wedding", 2))
    expect(reduce(replaced, { type: "ended", id: 1 })).toEqual(replaced)
  })

  test("ignores a start that resolves after a newer preview or a stop", () => {
    const replaced = reduce(playing("road", 1), { type: "play", sound: "wedding", id: 2 })
    expect(reduce(replaced, { type: "started", id: 1, isPlaying: true })).toEqual(replaced)
    expect(reduce(null, { type: "started", id: 1, isPlaying: true })).toBeNull()
  })

  test("stays cleared when the end arrives before the start", () => {
    const requested = reduce(null, { type: "play", sound: "road", id: 1 })
    const ended = reduce(requested, { type: "ended", id: 1 })
    expect(reduce(ended, { type: "started", id: 1, isPlaying: true })).toBeNull()
  })
})
