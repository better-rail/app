import { afterEach, beforeEach, describe, expect, mock, setSystemTime, spyOn, test } from "bun:test"
import React from "react"
import { act, create, type ReactTestRenderer } from "react-test-renderer"
import { QueryClient, setLogger } from "react-query/core"
import { Platform, View } from "react-native"
import { getE2ERoutes } from "@/services/api/e2e-route-fixtures"
import type { RouteItem } from "@/services/api"
import { routeListDayQueryKey, type RouteData } from "./route-list-query"

const friday = new Date(2026, 9, 9, 9, 11)
const fridayRoutes = getE2ERoutes("1600", "3100", "2026-10-09", "09:11")
const sundayRoutes = getE2ERoutes("1600", "3100", "2026-10-11", "04:40")
const queryKey = routeListDayQueryKey("1600", "3100", friday.getTime())
const post = mock()
const alert = mock()
// Bun resolves the web batching host; the app uses React Native's equivalent.
mock.module("react-dom", () => ({ default: { unstable_batchedUpdates: (callback: () => void) => callback() } }))
const { QueryClientProvider }: typeof import("react-query") = require("react-query")

// Replace native hosts and unrelated screen features; keep the screen, stores,
// date search, query cache, warning and date header connected as in the app.
mock.module("@/services/api/rail-api", () => ({ railApi: { axiosInstance: { post } } }))
mock.module("burnt", () => ({ alert }))
mock.module("expo-router", () => ({
  useIsFocused: () => true,
  useRouter: () => ({ push: mock() }),
  useLocalSearchParams: () => ({ originId: "1600", destinationId: "3100", time: String(friday.getTime()), enableQuery: "true" }),
  Stack: { Toolbar: Object.assign(({ children }: { children: React.ReactNode }) => <>{children}</>, { View: "ToolbarView" }) },
  Redirect: () => null,
}))
mock.module("expo-glass-effect", () => ({ GlassView: "GlassView" }))
mock.module("@/components/theme-background/theme-background", () => ({ ThemeBackground: () => null }))
mock.module("@/utils/liquid-glass", () => ({ isLiquidGlassSupported: true }))
mock.module("react-native-unistyles", () => ({
  StyleSheet: { create: () => ({}) },
  useUnistyles: () => ({ theme: { colors: { primary: "blue" } } }),
}))
mock.module("@/theme", () => ({ color: { primary: "blue" }, fontScale: 1, spacing: [2, 4, 8, 12, 16, 24, 32, 48, 64] }))
mock.module("@/components", () => ({
  Screen: ({ children }: { children: React.ReactNode }) => <>{children}</>,
  Text: ({ text, children, ...props }: { text?: string; children?: React.ReactNode }) =>
    React.createElement("Text", props, text ?? children),
  RouteDetailsHeader: () => null,
  WebsiteHandoff: () => null,
  RouteCard: "RouteCard",
  RouteCardHeight: 75,
  RouteCardHeightWithHeader: 95,
  Button: "Button",
}))
mock.module("expo-network", () => ({ useNetworkState: () => ({ isInternetReachable: true }) }))
mock.module("expo-observe", () => ({ useObserve: () => ({ markInteractive: mock() }) }))
mock.module("react-native-reanimated", () => ({ useSharedValue: (value: number) => ({ value }) }))
mock.module("react-native-haptic-feedback", () => ({ default: { trigger: mock() } }))
mock.module("posthog-react-native", () => ({ useFeatureFlag: () => false }))
mock.module("@/services/analytics", () => ({ setAnalyticsUserProperty: mock(), setAnalyticsUserProperties: mock() }))
mock.module("@/utils/hour-index", () => ({ isHourIndexSupported: () => false }))

const { RouteApi }: typeof import("@/services/api/route-api") = require("@/services/api/route-api")
const {
  useTrainRoutesStore,
  resetTrainRoutesStore,
}: typeof import("@/models/train-routes/train-routes") = require("@/models/train-routes/train-routes")
const {
  useSettingsStore,
  resetSettingsStore,
}: typeof import("@/models/settings/settings") = require("@/models/settings/settings")
const {
  useRoutePlanStore,
  resetRoutePlanStore,
}: typeof import("@/models/route-plan/route-plan") = require("@/models/route-plan/route-plan")
mock.module("@/models", () => ({
  useTrainRoutesStore,
  useSettingsStore,
  useRoutePlanStore,
  useRideStore: (selector: (state: { route: null; isRouteActive: () => boolean }) => unknown) =>
    selector({ route: null, isRouteActive: () => false }),
}))
const { RouteListWarning }: typeof import("./components/route-list-warning") = require("./components/route-list-warning")
const {
  ResultDateCard,
  RESULT_DATE_CARD_HEIGHT,
}: typeof import("./components/result-date-card") = require("./components/result-date-card")
const {
  AlternativeRoutesRow,
  alternativeRowPadding,
}: typeof import("./components/alternative-routes-row") = require("./components/alternative-routes-row")
mock.module("./components", () => ({
  RouteListWarning,
  AlternativeRoutesRow,
  alternativeRowPadding,
  ResultDateCard,
  RESULT_DATE_CARD_HEIGHT,
  RouteListError: "RouteListError",
  NoTrainsFoundMessage: "NoTrainsFoundMessage",
  FilteredTrainsMessage: "FilteredTrainsMessage",
  DateScroll: () => null,
  HourIndexBar: () => null,
  HOUR_INDEX_MAX_FONT_SCALE: 1.5,
}))
function TestLegendList(props: {
  data: RouteData[]
  renderItem: (props: { item: RouteData; index: number }) => React.ReactNode
}) {
  return (
    <View>
      {props.data.map((item, index) => (
        <React.Fragment key={index}>{props.renderItem({ item, index })}</React.Fragment>
      ))}
    </View>
  )
}
mock.module("@legendapp/list/react-native", () => ({ LegendList: TestLegendList }))
const { RouteListScreen }: typeof import("./route-list-screen") = require("./route-list-screen")
const {
  useNavigationParamsStore,
}: typeof import("@/models/navigation-params/navigation-params") = require("@/models/navigation-params/navigation-params")
Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true })

// The timetable answers per date, without the open stations' trains unless a test adds them
const byDate =
  (routesOn: (date: string) => RouteItem[] | Promise<RouteItem[]>) =>
  async (_origin: string, _destination: string, date: string) => ({ routes: await routesOn(date) })

let client: QueryClient
let renderer: ReactTestRenderer | undefined
let timetable: ReturnType<typeof spyOn> | undefined
let errorLog: ReturnType<typeof spyOn>

beforeEach(() => {
  setSystemTime(friday)
  Object.defineProperty(Platform, "OS", { value: "ios", configurable: true })
  resetTrainRoutesStore()
  resetSettingsStore()
  useRoutePlanStore.setState({ date: friday, dateType: "departure" })
  useSettingsStore.setState({ seenTrainInfoPrompt: true })
  post.mockReset()
  alert.mockClear()
  errorLog = spyOn(console, "error").mockImplementation(() => {})
  setLogger({ log: console.log, warn: console.warn, error: () => {} })
  client = new QueryClient({ defaultOptions: { queries: { staleTime: Infinity, cacheTime: Infinity, retry: false } } })
})

afterEach(async () => {
  await act(() => renderer?.unmount())
  renderer = undefined
  timetable?.mockRestore()
  timetable = undefined
  client.clear()
  resetTrainRoutesStore()
  resetSettingsStore()
  resetRoutePlanStore()
  errorLog.mockRestore()
  setLogger(console)
  setSystemTime()
})

async function renderScreen() {
  await act(() => {
    renderer = create(
      <QueryClientProvider client={client}>
        <RouteListScreen />
      </QueryClientProvider>,
    )
  })
  await act(async () => {
    await Bun.sleep(0)
  })
}

function expectSundayWarning() {
  const warning = renderer!.root.findByType(RouteListWarning)
  expect(warning.props).toMatchObject({
    requestedTime: friday.getTime(),
    routesDate: sundayRoutes[0].departureTime,
    warningType: "different-date",
  })
  expect(renderer!.root.findByProps({ testID: "route-list-warning" })).toBeDefined()
  expect(renderer!.root.findByProps({ testID: "route-results-date" })).toBeDefined()
  const list = renderer!.root.findByType(TestLegendList)
  expect(list.props.data[list.props.initialScrollIndex.index]).toBe(new Date(sundayRoutes[0].departureTime).toDateString())
  expect(list.props.stickyHeaderIndices).toEqual([0])
}

describe("Friday search with Sunday trains", () => {
  test.each(["fresh", "cached"])("%s warnings survive refreshes and clear when Friday trains return", async (source) => {
    timetable = spyOn(RouteApi.prototype, "searchRoutes").mockImplementation(
      byDate((date) => (date === "2026-10-11" ? sundayRoutes : [])),
    )
    if (source === "cached") {
      await client.fetchQuery(queryKey, () => useTrainRoutesStore.getState().getRoutes("1600", "3100", friday.getTime()))
    }
    await renderScreen()
    expectSundayWarning()
    expect(alert).not.toHaveBeenCalled()

    await act(async () => {
      await client.refetchQueries(queryKey, { exact: true })
      await Bun.sleep(0)
    })
    expectSundayWarning()
    await act(async () => {
      await Bun.sleep(650)
    })
    expect(alert).toHaveBeenCalledTimes(1)
    expectSundayWarning()

    let rejectRefresh!: (error: Error) => void
    timetable.mockImplementationOnce(
      () =>
        new Promise((_, reject) => {
          rejectRefresh = reject
        }),
    )
    let refresh!: Promise<void>
    await act(async () => {
      refresh = client.refetchQueries(queryKey, { exact: true }, { throwOnError: true })
      await Bun.sleep(0)
    })
    expectSundayWarning()
    const error = new Error("Offline")
    await act(async () => {
      rejectRefresh(error)
      await expect(refresh).rejects.toBe(error)
      await Bun.sleep(0)
    })
    expectSundayWarning()
    expect(alert).toHaveBeenCalledTimes(1)

    timetable.mockImplementation(
      byDate((date) => {
        if (date === "2026-10-09") return fridayRoutes
        return date === "2026-10-11" ? sundayRoutes : []
      }),
    )
    await act(async () => {
      await client.refetchQueries(queryKey, { exact: true })
      await Bun.sleep(0)
    })
    const list = renderer!.root.findByType(TestLegendList)
    expect(list.props.data).toEqual([friday.toDateString(), ...fridayRoutes])
    expect(list.props.stickyHeaderIndices).toEqual([])
    expect(renderer!.root.findAllByProps({ testID: "route-list-warning" })).toHaveLength(0)
  })

  test("a failed next-day load can be retried immediately while preserving the fallback warning", async () => {
    timetable = spyOn(RouteApi.prototype, "searchRoutes").mockImplementation(
      byDate((date) => {
        if (date === "2026-10-12") throw new Error("Offline")
        return date === "2026-10-11" ? sundayRoutes : []
      }),
    )
    await renderScreen()
    const nextDayButton = () => renderer!.root.findByType(TestLegendList).props.ListFooterComponent

    await act(async () => {
      nextDayButton().props.setTime()
      await Bun.sleep(0)
    })
    expectSundayWarning()

    const mondayRoutes = getE2ERoutes("1600", "3100", "2026-10-12", "09:11")
    timetable.mockImplementation(
      byDate((date) => {
        if (date === "2026-10-12") return mondayRoutes
        return date === "2026-10-11" ? sundayRoutes : []
      }),
    )
    await act(async () => {
      nextDayButton().props.setTime()
      await Bun.sleep(0)
    })
    expect(renderer!.root.findByType(TestLegendList).props.data).toEqual([
      new Date(sundayRoutes[0].departureTime).toDateString(),
      ...sundayRoutes,
      new Date(mondayRoutes[0].departureTime).toDateString(),
      ...mondayRoutes,
    ])
    expect(renderer!.root.findByProps({ testID: "route-list-warning" })).toBeDefined()
  })

  test("a network failure shows a request error instead of searching another date", async () => {
    post.mockRejectedValue(new Error("Offline"))
    await renderScreen()
    expect(renderer!.root.findByProps({ errorType: "request-error" })).toBeDefined()
    expect(renderer!.root.findAllByProps({ testID: "route-list-warning" })).toHaveLength(0)
    expect(post).toHaveBeenCalledTimes(1)
  })
})

describe("Night search from a station closed for the night", () => {
  const HOUR = 60 * 60_000
  const alternativeStations = { originId: "1600", destinationId: "3700" }
  const [asked, later] = fridayRoutes
  // The route moved to leave at `time`, as another train
  const leavingAt = (route: RouteItem, time: number, trainNumberOffset = 0) => {
    const shift = time - route.departureTime
    return {
      ...route,
      departureTime: time,
      arrivalTime: route.arrivalTime + shift,
      trains: route.trains.map((train) => ({
        ...train,
        trainNumber: train.trainNumber + trainNumberOffset,
        departureTime: train.departureTime + shift,
        arrivalTime: train.arrivalTime + shift,
      })),
    }
  }
  // Two trains from the open station, an hour apart, after the asked station's own train
  const nightRoutes = [1, 2].map((hours) => ({
    ...leavingAt(later, asked.departureTime + hours * HOUR, hours),
    alternativeStations,
  }))

  test("lists the open station's trains in one card, and opens them with that station", async () => {
    timetable = spyOn(RouteApi.prototype, "searchRoutes").mockImplementation(async (_origin, _destination, date) =>
      date === "2026-10-09" ? { routes: [asked], alternative: { ...alternativeStations, routes: nightRoutes } } : { routes: [] },
    )
    await renderScreen()

    const list = renderer!.root.findByType(TestLegendList)
    const departures = (list.props.data as RouteData[]).map((item) => (typeof item === "string" ? item : item.departureTime))
    expect(departures).toEqual([friday.toDateString(), asked.departureTime, ...nightRoutes.map((route) => route.departureTime)])
    const rows = renderer!.root.findAllByType(AlternativeRoutesRow)
    expect(rows.map((row) => row.props.position)).toEqual(["first", "last"])
    expect(renderer!.root.findAllByProps({ testID: "alternative-routes-card" })).toHaveLength(1)

    const nightCard = rows[0].findByType("RouteCard" as never)
    expect(nightCard.props).toMatchObject({ originId: "1600", destinationId: "3700" })
    await act(() => nightCard.props.onPress())
    expect(useNavigationParamsStore.getState()).toMatchObject({ originId: "1600", destinationId: "3700" })
  })

  test("doesn't warn of no trains at the asked hour when the open station has some", async () => {
    const morning = leavingAt(asked, friday.getTime() + 3 * HOUR)
    const atTheAskedHour = { ...leavingAt(nightRoutes[0], friday.getTime() + 10 * 60_000), alternativeStations }
    timetable = spyOn(RouteApi.prototype, "searchRoutes").mockImplementation(async (_origin, _destination, date) =>
      date === "2026-10-09"
        ? { routes: [morning], alternative: { ...alternativeStations, routes: [atTheAskedHour] } }
        : { routes: [] },
    )
    await renderScreen()
    expect(renderer!.root.findAllByProps({ testID: "route-list-warning" })).toHaveLength(0)
    const list = renderer!.root.findByType(TestLegendList)
    expect(list.props.data[list.props.initialScrollIndex.index + 1].departureTime).toBe(atTheAskedHour.departureTime)
  })

  test("warns as before when neither station has trains near the asked hour", async () => {
    const morning = leavingAt(asked, friday.getTime() + 3 * HOUR)
    timetable = spyOn(RouteApi.prototype, "searchRoutes").mockImplementation(async (_origin, _destination, date) =>
      date === "2026-10-09" ? { routes: [morning] } : { routes: [] },
    )
    await renderScreen()
    expect(renderer!.root.findByProps({ testID: "route-list-warning" })).toBeDefined()
  })
})
