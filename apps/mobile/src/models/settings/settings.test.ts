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

test("station alerts: adding, narrowing to lines and days, removing", () => {
  const store = useSettingsStore.getState()
  store.setStationAlert("3700")
  store.setStationAlert("3500", { lineIds: ["1", "2"] })
  expect(useSettingsStore.getState().stationAlerts).toEqual([
    { stationId: "3700", lineIds: null, dayTypes: null },
    { stationId: "3500", lineIds: ["1", "2"], dayTypes: null },
  ])

  // Changing one choice keeps the other and the station's place; an empty set means every one.
  store.setStationAlert("3700", { dayTypes: ["night", "night"] })
  store.setStationAlert("3700", { lineIds: ["7"] })
  store.setStationAlert("3500", { lineIds: [] })
  expect(useSettingsStore.getState().stationAlerts).toEqual([
    { stationId: "3700", lineIds: ["7"], dayTypes: ["night"] },
    { stationId: "3500", lineIds: null, dayTypes: null },
  ])

  store.removeStationAlert("3700")
  expect(useSettingsStore.getState().stationAlerts).toEqual([{ stationId: "3500", lineIds: null, dayTypes: null }])
})

test("station alerts survive persistence and the old per-station list migrates to every line", () => {
  useSettingsStore.getState().setStationAlert("3700", { lineIds: ["1"], dayTypes: ["weekday"] })
  useSettingsStore.getState().setStationAlertsToken("device-token-1234567890")
  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)
  expect(useSettingsStore.getState().stationAlerts).toEqual([{ stationId: "3700", lineIds: ["1"], dayTypes: ["weekday"] }])
  expect(useSettingsStore.getState().stationAlertsToken).toBe("device-token-1234567890")

  // An older build kept only whether it was registered: the token is unknown ("").
  resetSettingsStore()
  hydrateSettingsStore({ stationAlertsRegistered: true, delayGuardsRegistered: false })
  expect(useSettingsStore.getState().stationAlertsToken).toBe("")
  expect(useSettingsStore.getState().delayGuardsToken).toBeNull()

  resetSettingsStore()
  hydrateSettingsStore({ stationsNotifications: ["3700", "3500", "3700"] })
  expect(useSettingsStore.getState().stationAlerts).toEqual([
    { stationId: "3700", lineIds: null, dayTypes: null },
    { stationId: "3500", lineIds: null, dayTypes: null },
  ])

  resetSettingsStore()
  hydrateSettingsStore({
    stationAlerts: [{ stationId: "3700", lineIds: [], dayTypes: ["night", "sometime"] }, { lineIds: null }, "junk"],
  })
  expect(useSettingsStore.getState().stationAlerts).toEqual([{ stationId: "3700", lineIds: null, dayTypes: ["night"] }])
})

test("delay guards: adding, changing the threshold, removing, persisting", () => {
  const store = useSettingsStore.getState()
  const guard = {
    trainNumber: 230,
    originStationId: "3500",
    destinationStationId: "5900",
    departureTime: "08:30",
    thresholdMinutes: 3,
  }
  store.setDelayGuard(guard)
  store.setDelayGuard({ ...guard, trainNumber: 232, departureTime: "09:00" })
  store.setDelayGuard({ ...guard, thresholdMinutes: 5 })
  expect(useSettingsStore.getState().delayGuards).toEqual([
    { ...guard, thresholdMinutes: 5 },
    { ...guard, trainNumber: 232, departureTime: "09:00" },
  ])

  const snapshot = getSettingsSnapshot(useSettingsStore.getState())
  resetSettingsStore()
  hydrateSettingsStore(snapshot)
  expect(useSettingsStore.getState().delayGuards).toHaveLength(2)

  useSettingsStore.getState().removeDelayGuard("230@3500")
  expect(useSettingsStore.getState().delayGuards).toEqual([{ ...guard, trainNumber: 232, departureTime: "09:00" }])

  resetSettingsStore()
  hydrateSettingsStore({ delayGuards: [{ ...guard, thresholdMinutes: 99 }, { trainNumber: "x" }, guard] })
  expect(useSettingsStore.getState().delayGuards).toEqual([{ ...guard, thresholdMinutes: 3 }])
})
