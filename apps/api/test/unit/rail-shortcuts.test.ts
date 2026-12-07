import { afterEach, beforeEach, expect, mock, test } from "bun:test"
import { mergeShortcutTravels, shortcutChanges } from "../../src/requests/rail-shortcuts"
import type { RailTimetableSearch } from "../../src/requests/rail-api"
import { searchTravels } from "../../src/requests/route-api"
import type { RailApiGetRoutesResult, RailApiRouteItem, Train } from "../../src/types/rail-response"

const DATE = "2026-11-23"
const JERUSALEM = 680
const PAATE_MODIIN = 300
const UNIVERSITY = 3600
const HOF_HACARMEL = 2300

const train = (trainNumber: number, from: number, to: number, departure: string, arrival: string) =>
  ({
    trainNumber,
    orignStation: from,
    destinationStation: to,
    departureTime: `${DATE}T${departure}:00`,
    arrivalTime: `${DATE}T${arrival}:00`,
    stopStations: [],
  }) as unknown as Train

const travel = (...trains: Train[]) =>
  ({ departureTime: trains[0].departureTime, arrivalTime: trains[trains.length - 1].arrivalTime, trains }) as RailApiRouteItem

const trainNumbers = (travels: RailApiRouteItem[]) => travels.map((t) => t.trains.map((x) => x.trainNumber).join("-"))

// The 09:56 changes onto train 110 at Tel Aviv University; the 10:03 catches the
// same train at Pa'ate Modi'in, leaving seven minutes later.
const rail = [travel(train(728, JERUSALEM, UNIVERSITY, "09:56", "10:42"), train(110, UNIVERSITY, HOF_HACARMEL, "11:02", "11:49"))]
const viaPaateModiin = [
  travel(train(558, JERUSALEM, PAATE_MODIIN, "10:03", "10:18"), train(110, PAATE_MODIIN, HOF_HACARMEL, "10:25", "11:49")),
]

const search: RailTimetableSearch = {
  fromStation: JERUSALEM,
  toStation: HOF_HACARMEL,
  date: DATE,
  hour: "08:00",
  scheduleType: "ByDeparture",
  languageId: "Hebrew",
}
const railResult = { result: { travels: rail } }
const realFetch = globalThis.fetch

beforeEach(() => {
  process.env.RAIL_URL = "https://rail-api.rail.co.il"
  process.env.RAIL_API_KEY = "key"
  process.env.RAIL_DATA_SOURCE = "rail"
})
afterEach(() => {
  globalThis.fetch = realFetch
  delete process.env.RAIL_DATA_SOURCE
})

test("adds the Pa'ate Modi'in change and keeps the rail API journey it beats", () => {
  // Apps look up a saved ride on the 09:56 by its exact trains, so it has to stay.
  expect(trainNumbers(mergeShortcutTravels(rail, viaPaateModiin, PAATE_MODIIN))).toEqual(["728-110", "558-110"])
})

test("returns the rail API's answer as is when the extra search runs out of time", async () => {
  globalThis.fetch = mock(() => new Promise<Response>(() => {})) as unknown as typeof fetch
  expect(await shortcutChanges(search, { budgetMs: 50 }).addTo(railResult)).toBe(railResult)
})

test("stops the extra search's requests once it runs out of time or isn't wanted", async () => {
  const signals: AbortSignal[] = []
  globalThis.fetch = mock((_url: string, init?: RequestInit) => {
    signals.push(init!.signal!)
    return new Promise<Response>((_resolve, reject) => init?.signal?.addEventListener("abort", () => reject(init.signal!.reason)))
  }) as unknown as typeof fetch

  await shortcutChanges(search, { budgetMs: 50 }).addTo(railResult)
  expect(signals).toHaveLength(2)
  expect(signals.every((signal) => signal.aborted)).toBe(true)

  signals.length = 0
  const unwanted = shortcutChanges(search)
  await Bun.sleep(5)
  unwanted.cancel()
  expect(signals).toHaveLength(2)
  expect(signals.every((signal) => signal.aborted)).toBe(true)
})

test("leaves searches no change is known for alone", async () => {
  globalThis.fetch = mock(() => Promise.reject(new Error("no request expected"))) as unknown as typeof fetch
  expect(await shortcutChanges({ ...search, fromStation: HOF_HACARMEL, toStation: JERUSALEM }).addTo(railResult)).toBe(railResult)
  expect(globalThis.fetch).not.toHaveBeenCalled()
})

const toPaateModiin = [
  travel(train(558, JERUSALEM, PAATE_MODIIN, "10:03", "10:18")),
  // Late enough that a change-station search would look past midnight for the next train on.
  travel(train(598, JERUSALEM, PAATE_MODIIN, "23:20", "23:35")),
]
const onward = [travel(train(110, PAATE_MODIIN, HOF_HACARMEL, "10:25", "11:49"))]

/** Answers each rail API search from the fixtures above, and records it. */
const railApi = () => {
  const searched: RailTimetableSearch[] = []
  globalThis.fetch = mock(async (_url: string, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body)) as RailTimetableSearch
    searched.push(body)
    const travels = body.toStation === PAATE_MODIIN ? toPaateModiin : body.fromStation === PAATE_MODIIN ? onward : rail
    return Response.json({ result: { travels } })
  }) as unknown as typeof fetch
  return searched
}

test("starts the extra search before the rail API's own answer comes in", async () => {
  const searched = railApi()
  shortcutChanges(search)
  await new Promise((resolve) => setTimeout(resolve, 0))
  expect(searched).toHaveLength(2)
})

const lookUpRide = (trains: number[]) => searchTravels(JERUSALEM, HOF_HACARMEL, `${DATE}T08:00:00`, "he", { trains })

test("a ride lookup skips the extra search when the rail API's answer has the ride's trains", async () => {
  const searched = railApi()
  expect(trainNumbers(await lookUpRide([728, 110]))).toEqual(["728-110"])
  expect(searched).toHaveLength(1)
})

test("a ride lookup finds a ride on a Pa'ate Modi'in change, without looking into the next day", async () => {
  const searched = railApi()
  expect(trainNumbers(await lookUpRide([558, 110]))).toEqual(["728-110", "558-110"])
  expect(searched).toHaveLength(3)
})

// The Moshe Dayan change, from the December 8, 2026 timetable. Once an hour the
// Be'er Sheva-Herzliya train runs from Moshe Dayan straight to HaHagana, past Bat
// Yam and Holon, and a local leaves Moshe Dayan for them a few minutes after it.
const BEER_SHEVA = 7320
const MOSHE_DAYAN = 9800
const YOSEFTAL = 4680
const HOLON_JUNCTION = 4640
const HAHAGANA = 4900
const ASHDOD = 5800
const HERZLIYA = 3500

type Pair = `${number}>${number}`
/** Answers each rail API search by its exact stations, and records the pairs searched. */
const railApiByPair = (answers: Record<Pair, RailApiRouteItem[]>) => {
  const searched: Pair[] = []
  globalThis.fetch = mock(async (_url: string, init?: RequestInit) => {
    const { fromStation, toStation } = JSON.parse(String(init?.body)) as RailTimetableSearch
    const pair: Pair = `${fromStation}>${toStation}`
    searched.push(pair)
    return Response.json({ result: { travels: answers[pair] ?? [] } })
  }) as unknown as typeof fetch
  return searched
}

test("adds the Moshe Dayan change from Be'er Sheva to Bat Yam, and moves startFromIndex past it", async () => {
  // The rail API offers the 06:40 by Lod (a change at HaHagana) and the 07:34; the
  // 07:12 skips Bat Yam, but changes at Moshe Dayan onto the 08:43 local.
  const rail = [
    travel(train(24, BEER_SHEVA, HAHAGANA, "06:40", "08:10"), train(621, HAHAGANA, YOSEFTAL, "08:20", "08:27")),
    travel(train(628, BEER_SHEVA, YOSEFTAL, "07:34", "09:02")),
  ]
  const searched = railApiByPair({
    [`${BEER_SHEVA}>${MOSHE_DAYAN}`]: [
      travel(train(626, BEER_SHEVA, MOSHE_DAYAN, "07:12", "08:36")),
      travel(train(628, BEER_SHEVA, MOSHE_DAYAN, "07:34", "08:55")),
    ],
    [`${MOSHE_DAYAN}>${YOSEFTAL}`]: [
      travel(train(314, MOSHE_DAYAN, YOSEFTAL, "08:43", "08:48")),
      travel(train(628, MOSHE_DAYAN, YOSEFTAL, "08:55", "09:02")),
    ],
  })
  const asked = { ...search, fromStation: BEER_SHEVA, toStation: YOSEFTAL, hour: "07:20" }

  const result = await shortcutChanges(asked).addTo({ result: { travels: rail, startFromIndex: 0 } } as RailApiGetRoutesResult)
  expect(searched.sort()).toEqual([`${BEER_SHEVA}>${MOSHE_DAYAN}`, `${MOSHE_DAYAN}>${YOSEFTAL}`])
  expect(trainNumbers(result.result.travels)).toEqual(["24-621", "626-314", "628"])
  // The travel before the first leaving at 07:20 or later, now the 07:12.
  expect(result.result.startFromIndex).toBe(1)
})

test("adds the Moshe Dayan change from Bat Yam to Be'er Sheva", async () => {
  // The 06:42 local reaches Moshe Dayan for the 06:54 south, ahead of the rail
  // API's 07:02 by HaHagana; the 07:12 local reaches it after the train south left.
  const rail = [
    travel(train(613, YOSEFTAL, BEER_SHEVA, "06:27", "07:59")),
    travel(train(620, YOSEFTAL, HAHAGANA, "07:02", "07:13"), train(21, HAHAGANA, BEER_SHEVA, "07:20", "08:53")),
  ]
  const searched = railApiByPair({
    [`${YOSEFTAL}>${MOSHE_DAYAN}`]: [
      travel(train(301, YOSEFTAL, MOSHE_DAYAN, "06:42", "06:49")),
      travel(train(303, YOSEFTAL, MOSHE_DAYAN, "07:12", "07:19")),
    ],
    [`${MOSHE_DAYAN}>${BEER_SHEVA}`]: [
      travel(train(615, MOSHE_DAYAN, BEER_SHEVA, "06:54", "08:19")),
      travel(train(619, MOSHE_DAYAN, BEER_SHEVA, "07:54", "09:19")),
    ],
  })
  const asked = { ...search, fromStation: YOSEFTAL, toStation: BEER_SHEVA, hour: "07:00" }

  const result = await shortcutChanges(asked).addTo({ result: { travels: rail } } as RailApiGetRoutesResult)
  expect(searched.sort()).toEqual([`${YOSEFTAL}>${MOSHE_DAYAN}`, `${MOSHE_DAYAN}>${BEER_SHEVA}`])
  // The 07:12 local onto the 07:54 is beaten by nothing the rail API offers, so it stays.
  expect(trainNumbers(result.result.travels)).toEqual(["613", "301-615", "620-21", "303-619"])
})

test("lists a Moshe Dayan change ahead of a slower rail API journey on the same first train", () => {
  // Recurring rides auto-start the first journey at their departure time.
  const rail = [travel(train(646, BEER_SHEVA, ASHDOD, "12:12", "13:13"), train(648, ASHDOD, HOLON_JUNCTION, "13:30", "14:11"))]
  const via = [
    travel(train(646, BEER_SHEVA, MOSHE_DAYAN, "12:12", "13:36"), train(320, MOSHE_DAYAN, HOLON_JUNCTION, "13:43", "13:56")),
  ]
  expect(trainNumbers(mergeShortcutTravels(rail, via, MOSHE_DAYAN))).toEqual(["646-320", "646-648"])
})

test("looks for the Moshe Dayan change only between the western Negev line and Bat Yam and Holon", async () => {
  const searched = railApiByPair({})
  const railAnswer = { result: { travels: rail } } as RailApiGetRoutesResult
  for (const [fromStation, toStation] of [
    [BEER_SHEVA, HERZLIYA],
    [MOSHE_DAYAN, YOSEFTAL],
    [YOSEFTAL, HOLON_JUNCTION],
  ]) {
    expect(await shortcutChanges({ ...search, fromStation, toStation }).addTo(railAnswer)).toBe(railAnswer)
  }
  expect(searched).toEqual([])
})
