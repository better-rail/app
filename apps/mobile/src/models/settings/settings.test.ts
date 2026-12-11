import { test, expect, beforeEach } from "bun:test"
import {
  useSettingsStore,
  hydrateSettingsStore,
  getSettingsSnapshot,
  resetSettingsStore,
  filterRouteData,
  type MaxChanges,
} from "./settings"
import routeFiltersFixture from "../../../test/fixtures/route-filters.json"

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

// Shared with the native iOS tests (RouteListTests.swift)
function asMaxChanges(value: number | null): MaxChanges {
  if (value !== null && value !== 0 && value !== 1) throw new Error(`Invalid maxChanges ${value}`)
  return value
}

const isDateRow = (row: string) => /^\d{4}-\d{2}-\d{2}$/.test(row)

for (const group of routeFiltersFixture.groups) {
  test(`filterRouteData ${group.name}`, () => {
    const routes = new Map<string, { trains: number[]; isMuchLonger: boolean; overtakenBy?: object }>(
      Object.entries(group.routes).map(([id, spec]: [string, { legs: number; isMuchLonger?: boolean; overtaken?: boolean }]) => [
        id,
        {
          trains: Array.from({ length: spec.legs }, (_, index) => index + 1),
          isMuchLonger: spec.isMuchLonger ?? false,
          ...(spec.overtaken ? { overtakenBy: { departureTime: 2, arrivalTime: 3, trainNumbers: [5] } } : {}),
        },
      ]),
    )
    const toRow = (row: string) => (isDateRow(row) ? row : routes.get(row)!)
    const data = group.rows.map(toRow)

    for (const { hideSlowTrains, maxChanges, expected } of group.cases) {
      const filtered = filterRouteData(data, { hideSlowTrains, maxChanges: asMaxChanges(maxChanges) })
      expect(filtered).toEqual(expected.map(toRow))
      if (!hideSlowTrains && maxChanges === null) expect(filtered).toBe(data)
    }
  })
}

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
