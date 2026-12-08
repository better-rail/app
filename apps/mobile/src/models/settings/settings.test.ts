import { test, expect, beforeEach } from "bun:test"
import { useSettingsStore, hydrateSettingsStore, getSettingsSnapshot, resetSettingsStore, filterRouteData } from "./settings"

beforeEach(resetSettingsStore)

test("can be created with default state", () => {
  const state = useSettingsStore.getState()

  expect(state).toBeTruthy()
  expect(state.profileCode).toBe(0)
  expect(state.hideSlowTrains).toBe(false)
  expect(state.maxChanges).toBe(null)
  expect(state.trainSearchCount).toBe(0)
  expect(state.colorScheme).toBe("automatic")
})

test("persists and restores the color scheme preference", () => {
  useSettingsStore.getState().setColorScheme("dark")
  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)

  expect(useSettingsStore.getState().colorScheme).toBe("dark")

  hydrateSettingsStore({ colorScheme: "invalid" })
  expect(useSettingsStore.getState().colorScheme).toBe("automatic")
})

test("persists and restores the planner style", () => {
  expect(useSettingsStore.getState().plannerStyle).toBe("classic")

  useSettingsStore.getState().setPlannerStyle("photos")
  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)
  expect(useSettingsStore.getState().plannerStyle).toBe("photos")

  hydrateSettingsStore({ plannerStyle: "bogus" })
  expect(useSettingsStore.getState().plannerStyle).toBe("classic")

  hydrateSettingsStore({})
  expect(useSettingsStore.getState().plannerStyle).toBe("classic")
})

test("counts train searches and persists the count", () => {
  useSettingsStore.getState().recordTrainSearch()
  useSettingsStore.getState().recordTrainSearch()
  useSettingsStore.getState().recordTrainSearch()

  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)

  expect(useSettingsStore.getState().trainSearchCount).toBe(2)
})

test("normalizes persisted train search counts", () => {
  hydrateSettingsStore({})
  expect(useSettingsStore.getState().trainSearchCount).toBe(0)

  for (const trainSearchCount of ["1", -1, 1.5, Number.NaN, Number.POSITIVE_INFINITY, Number.MAX_SAFE_INTEGER + 1]) {
    hydrateSettingsStore({ trainSearchCount })
    expect(useSettingsStore.getState().trainSearchCount).toBe(0)
  }

  hydrateSettingsStore({ trainSearchCount: 10 })
  expect(useSettingsStore.getState().trainSearchCount).toBe(2)
})

test("migrates the legacy 'general' fare profile onto the rail API's id and keeps the others", () => {
  hydrateSettingsStore({ profileCode: 1 })
  expect(useSettingsStore.getState().profileCode).toBe(0)

  hydrateSettingsStore({ profileCode: 19 })
  expect(useSettingsStore.getState().profileCode).toBe(19)

  hydrateSettingsStore({})
  expect(useSettingsStore.getState().profileCode).toBe(0)
})

test("migrates hideCollectorTrains to hideSlowTrains", () => {
  hydrateSettingsStore({ hideCollectorTrains: true })

  const state = useSettingsStore.getState()
  expect(state.hideSlowTrains).toBe(true)
})

test("existing tip totals survive migration without a transaction ledger", () => {
  hydrateSettingsStore({ totalTip: 50 })
  expect(useSettingsStore.getState().totalTip).toBe(50)
  expect(useSettingsStore.getState().recordedTipTransactionIds).toEqual([])
})

test("transaction IDs survive persistence and prevent recounting after relaunch", () => {
  useSettingsStore.getState().recordTip("tip-1", 10)
  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)

  useSettingsStore.getState().recordTip("tip-1", 10)
  useSettingsStore.getState().recordTip("tip-2", 20)

  expect(useSettingsStore.getState().totalTip).toBe(30)
  expect(useSettingsStore.getState().recordedTipTransactionIds).toEqual(["tip-1", "tip-2"])
})

test("filterRouteData drops routes over the change limit and orphaned date headers", () => {
  const direct = { trains: [1], isMuchLonger: false }
  const oneChange = { trains: [1, 2], isMuchLonger: false }
  const twoChanges = { trains: [1, 2, 3], isMuchLonger: false }
  const data = ["Mon", direct, oneChange, "Tue", twoChanges, "Wed", oneChange]

  expect(filterRouteData(data, { hideSlowTrains: false, maxChanges: null })).toBe(data)
  expect(filterRouteData(data, { hideSlowTrains: false, maxChanges: 0 })).toEqual(["Mon", direct])
  expect(filterRouteData(data, { hideSlowTrains: false, maxChanges: 1 })).toEqual(["Mon", direct, oneChange, "Wed", oneChange])
})

test("filterRouteData hides slow trains", () => {
  const fast = { trains: [1], isMuchLonger: false }
  const slow = { trains: [1], isMuchLonger: true }
  const slowChange = { trains: [1, 2], isMuchLonger: true }
  const data = ["Mon", fast, slow, "Tue", slowChange]

  expect(filterRouteData(data, { hideSlowTrains: true, maxChanges: null })).toEqual(["Mon", fast])
  expect(filterRouteData(data, { hideSlowTrains: false, maxChanges: 0 })).toEqual(["Mon", fast, slow])
})

test("filterRouteData counts a route a later train beats as slow", () => {
  const fast = { trains: [1, 2], isMuchLonger: false }
  const overtaken = { trains: [1, 2], isMuchLonger: false, overtakenBy: { departureTime: 2, arrivalTime: 3, trainNumbers: [5] } }
  const data = ["Mon", overtaken, fast]

  expect(filterRouteData(data, { hideSlowTrains: true, maxChanges: null })).toEqual(["Mon", fast])
  expect(filterRouteData(data, { hideSlowTrains: false, maxChanges: null })).toBe(data)
})

test("persists the arrival alarm sound, falling back to the system default", () => {
  expect(useSettingsStore.getState().arrivalAlarmSound).toBe("default")

  useSettingsStore.getState().setArrivalAlarmSound("cancan")
  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)
  expect(useSettingsStore.getState().arrivalAlarmSound).toBe("cancan")

  hydrateSettingsStore({ arrivalAlarmSound: "unknown" })
  expect(useSettingsStore.getState().arrivalAlarmSound).toBe("default")
})
