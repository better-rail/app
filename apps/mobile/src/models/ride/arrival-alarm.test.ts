import { afterEach, expect, mock, test } from "bun:test"
import { createStore } from "zustand/vanilla"
import type { ArrivalAlarm } from "./ride"
import { useSettingsStore } from "@/models/settings/settings"

const original = { rideId: "ride", alarmId: "same-alarm", leadMinutes: 7, stops: [{ train: 1, fireDate: Date.now() - 60000 }] }
const delayed = Date.now() + 600000
const store = createStore(() => ({ id: original.rideId, arrivalAlarm: original as ArrivalAlarm, arrivalAlarmRangStops: [] }))
mock.module("./ride", () => ({ useRideStore: store }))

const updateSound = mock(async (_rideId: string, _alarmId: string, _sound: string) => true)
const schedule = mock(() => {
  throw new Error("A sound change must preserve the native schedule")
})
mock.module("@/utils/arrival-alarm-native", () => ({
  isArrivalAlarmSupported: () => true,
  arrivalAlarmAuthorization: mock(),
  canUseFullScreenAlarm: mock(),
  cancelArrivalAlarm: mock(),
  moveArrivalAlarm: mock(),
  requestArrivalAlarmAuthorization: mock(),
  getArrivalAlarm: async () => ({
    ...original,
    sound: "default",
    stops: [{ train: 1, fireDate: delayed, status: "scheduled" }],
  }),
  updateArrivalAlarmSound: updateSound,
  scheduleArrivalAlarm: schedule,
}))
mock.module("@/services/analytics", () => ({
  trackEvent: mock(),
  setAnalyticsUserProperty: mock(),
  setAnalyticsUserProperties: mock(),
}))

const { applyArrivalAlarmSound, initializeArrivalAlarm } = require("./arrival-alarm") as typeof import("./arrival-alarm")

afterEach(() => {
  store.setState({ arrivalAlarm: original })
  useSettingsStore.getState().setArrivalAlarmSound("default")
  updateSound.mockClear()
  schedule.mockClear()
})

test("changing the sound targets the existing native alarm even when the cached fire date has passed", async () => {
  useSettingsStore.getState().setArrivalAlarmSound("morning")
  expect(await applyArrivalAlarmSound()).toBe("enabled")
  expect(updateSound).toHaveBeenCalledWith(original.rideId, original.alarmId, "morning")
  expect(schedule).not.toHaveBeenCalled()
})

test("launch reconciles the native sound with the persisted choice and retains a delay received while closed", async () => {
  useSettingsStore.getState().setArrivalAlarmSound("morning")
  // The process may have exited after saving the preference but before native scheduling finished.
  store.setState({ arrivalAlarm: { ...original, sound: "morning" } })
  await initializeArrivalAlarm()
  expect(updateSound).toHaveBeenCalledWith(original.rideId, original.alarmId, "morning")
  expect(store.getState().arrivalAlarm).toEqual({ ...original, sound: "morning", stops: [{ train: 1, fireDate: delayed }] })
  expect(schedule).not.toHaveBeenCalled()
})
