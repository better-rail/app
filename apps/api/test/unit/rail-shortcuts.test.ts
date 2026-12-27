import { afterEach, beforeEach, expect, mock, test } from "bun:test"
import { dayListedInstead, mergeShortcutTravels, shortcutChanges } from "../../src/requests/rail-shortcuts"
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

test("adds a Pa'ate Modi'in change a later direct train beats, for the apps to mark better to wait", () => {
  // December 2026: the peak-hour 18:33 to Modi'in reaches Tel Aviv-HaShalom after the 18:41 direct train.
  const HASHALOM = 4600
  const rail = [travel(train(814, JERUSALEM, HASHALOM, "18:41", "19:17"))]
  const via = [
    travel(train(586, JERUSALEM, PAATE_MODIIN, "18:33", "18:48"), train(188, PAATE_MODIIN, HASHALOM, "18:55", "19:22")),
  ]
  expect(trainNumbers(mergeShortcutTravels(rail, via, PAATE_MODIIN))).toEqual(["586-188", "814"])
})

test("leaves out a change the rail API already offers, or beats leaving at the same time", () => {
  const same = travel(
    train(558, JERUSALEM, PAATE_MODIIN, "10:03", "10:18"),
    train(110, PAATE_MODIIN, HOF_HACARMEL, "10:25", "11:49"),
  )
  expect(mergeShortcutTravels([same], viaPaateModiin, PAATE_MODIIN)).toEqual([same])
  const faster = travel(
    train(558, JERUSALEM, PAATE_MODIIN, "10:03", "10:18"),
    train(112, PAATE_MODIIN, HOF_HACARMEL, "10:20", "11:40"),
  )
  expect(mergeShortcutTravels([faster], viaPaateModiin, PAATE_MODIIN)).toEqual([faster])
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

test("lists a Moshe Dayan change ahead of a slower rail API journey on the same first train", () => {
  // Recurring rides auto-start the first journey at their departure time.
  const rail = [travel(train(646, BEER_SHEVA, ASHDOD, "12:12", "13:13"), train(648, ASHDOD, HOLON_JUNCTION, "13:30", "14:11"))]
  const via = [
    travel(train(646, BEER_SHEVA, MOSHE_DAYAN, "12:12", "13:36"), train(320, MOSHE_DAYAN, HOLON_JUNCTION, "13:43", "13:56")),
  ]
  expect(trainNumbers(mergeShortcutTravels(rail, via, MOSHE_DAYAN))).toEqual(["646-320", "646-648"])
})

test("leaves searches no change is known for alone", async () => {
  const searched = railApiByPair({})
  const railAnswer = { result: { travels: rail } } as RailApiGetRoutesResult
  for (const [fromStation, toStation] of [
    [HOF_HACARMEL, JERUSALEM],
    [BEER_SHEVA, HERZLIYA],
    [MOSHE_DAYAN, YOSEFTAL],
    [YOSEFTAL, HOLON_JUNCTION],
  ]) {
    expect(await shortcutChanges({ ...search, fromStation, toStation }).addTo(railAnswer)).toBe(railAnswer)
  }
  expect(searched).toEqual([])
})

// The Hof HaCarmel change, from the December 27, 2026 timetable. The Eastern Line
// leaves Hof HaCarmel at xx:11 for Hadera-East, and every train from the north
// stops there first, but the rail API sends the north to Hadera-East by Tel Aviv.
const BAT_GALIM = 2200
const HAIFA_CENTER = 2100
const HADERA_EAST = 3900
const ROSH_HAAYIN_NORTH = 8800
const KARMIEL = 1840
const CAESAREA = 2820

const trainOn = (date: string, trainNumber: number, from: number, to: number, departure: string, arrival: string) =>
  ({
    ...train(trainNumber, from, to, departure, arrival),
    departureTime: `${date}T${departure}:00`,
    arrivalTime: `${date}T${arrival}:00`,
  }) as Train
const SUNDAY = "2026-12-27"
const sunday = (trainNumber: number, from: number, to: number, departure: string, arrival: string) =>
  trainOn(SUNDAY, trainNumber, from, to, departure, arrival)

// The rail API's way: two changes, in at 10:32.
const byTelAviv = travel(
  sunday(117, BAT_GALIM, UNIVERSITY, "08:28", "09:22"),
  sunday(628, UNIVERSITY, ROSH_HAAYIN_NORTH, "09:28", "09:49"),
  sunday(838, ROSH_HAAYIN_NORTH, HADERA_EAST, "09:57", "10:32"),
)
const toHofHaCarmel = [
  travel(sunday(117, BAT_GALIM, HOF_HACARMEL, "08:28", "08:34")),
  travel(sunday(167, BAT_GALIM, HOF_HACARMEL, "08:51", "08:57")),
  travel(sunday(69, BAT_GALIM, HOF_HACARMEL, "08:57", "09:04")),
]
const easternLine = [travel(sunday(839, HOF_HACARMEL, HADERA_EAST, "09:11", "09:33"))]

test("adds the Hof HaCarmel change onto the Eastern Line, only on the last train that makes it", async () => {
  const searched = railApiByPair({
    [`${BAT_GALIM}>${HOF_HACARMEL}`]: toHofHaCarmel,
    [`${HOF_HACARMEL}>${HADERA_EAST}`]: easternLine,
  })
  const asked = { ...search, fromStation: BAT_GALIM, toStation: HADERA_EAST, date: SUNDAY, hour: "08:00" }

  const result = await shortcutChanges(asked).addTo({
    result: { travels: [byTelAviv], startFromIndex: 0 },
  } as RailApiGetRoutesResult)
  expect(searched.sort()).toEqual([`${BAT_GALIM}>${HOF_HACARMEL}`, `${HOF_HACARMEL}>${HADERA_EAST}`])
  // The 08:28 and 08:51 make the same connection as the 08:57; the apps mark the 08:28 by Tel Aviv better to wait.
  expect(trainNumbers(result.result.travels)).toEqual(["117-628-838", "69-839"])
})

test("of two changes alike, adds the first", () => {
  const twice = [toHofHaCarmel[2], toHofHaCarmel[2]].map((first) => travel(first.trains[0], easternLine[0].trains[0]))
  const merged = mergeShortcutTravels([byTelAviv], twice, HOF_HACARMEL)
  expect(merged).toHaveLength(2)
  expect(merged[1]).toBe(twice[0])
})

test("adds the Hof HaCarmel change off the Eastern Line too", async () => {
  // The rail API's 09:33 from Hadera-East reaches Haifa Center at 12:00; the 09:32 to Hof HaCarmel has the rider there at 10:14.
  const rail = [
    travel(
      sunday(839, HADERA_EAST, ROSH_HAAYIN_NORTH, "09:33", "10:04"),
      sunday(631, ROSH_HAAYIN_NORTH, UNIVERSITY, "10:11", "10:32"),
      sunday(110, UNIVERSITY, HAIFA_CENTER, "11:02", "12:00"),
    ),
  ]
  railApiByPair({
    [`${HADERA_EAST}>${HOF_HACARMEL}`]: [travel(sunday(834, HADERA_EAST, HOF_HACARMEL, "09:32", "09:56"))],
    [`${HOF_HACARMEL}>${HAIFA_CENTER}`]: [travel(sunday(70, HOF_HACARMEL, HAIFA_CENTER, "10:04", "10:14"))],
  })
  const asked = { ...search, fromStation: HADERA_EAST, toStation: HAIFA_CENTER, date: SUNDAY, hour: "09:00" }

  const result = await shortcutChanges(asked).addTo({ result: { travels: rail } } as RailApiGetRoutesResult)
  expect(trainNumbers(result.result.travels)).toEqual(["834-70", "839-631-110"])
})

test("looks for the changes on the day the rail API lists instead of the one asked", async () => {
  // Asked on a Friday, the rail API lists Sunday's trains. Friday's leg to Hof HaCarmel never meets Sunday's Eastern Line.
  const FRIDAY = "2026-12-25"
  const searched: RailTimetableSearch[] = []
  globalThis.fetch = mock(async (_url: string, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body)) as RailTimetableSearch
    searched.push(body)
    const travels =
      body.toStation === HOF_HACARMEL
        ? body.date === FRIDAY
          ? [travel(trainOn(FRIDAY, 23, BAT_GALIM, HOF_HACARMEL, "08:08", "08:15"))]
          : toHofHaCarmel
        : easternLine
    return Response.json({ result: { travels } })
  }) as unknown as typeof fetch
  const asked = { ...search, fromStation: BAT_GALIM, toStation: HADERA_EAST, date: FRIDAY, hour: "08:00" }

  const result = await shortcutChanges(asked).addTo({ result: { travels: [byTelAviv] } } as RailApiGetRoutesResult)
  expect(trainNumbers(result.result.travels)).toEqual(["117-628-838", "69-839"])
  expect(searched.filter((body) => body.date === SUNDAY).map((body) => body.hour)).toEqual(["12:00", "12:00"])
})

test("the day the rail API lists instead of the asked one", () => {
  expect(dayListedInstead([byTelAviv], "2026-12-25")).toBe(SUNDAY)
  expect(dayListedInstead([byTelAviv], SUNDAY)).toBeUndefined()
  // Asked before 04:00, the rail API lists the previous service day.
  expect(dayListedInstead([byTelAviv], "2026-12-28")).toBeUndefined()
  expect(dayListedInstead([], SUNDAY)).toBeUndefined()
})

test("leaves Eastern Line searches the change doesn't help alone", async () => {
  const searched = railApiByPair({})
  const railAnswer = { result: { travels: [byTelAviv] } } as RailApiGetRoutesResult
  for (const [fromStation, toStation] of [
    // Karmiel's trains run through Hof HaCarmel, but never beat the coastal line to Rosh Ha'Ayin-North.
    [KARMIEL, ROSH_HAAYIN_NORTH],
    [ROSH_HAAYIN_NORTH, KARMIEL],
    // Caesarea's trains don't reach Hof HaCarmel.
    [CAESAREA, HADERA_EAST],
    [HOF_HACARMEL, HADERA_EAST],
  ]) {
    expect(await shortcutChanges({ ...search, fromStation, toStation }).addTo(railAnswer)).toBe(railAnswer)
  }
  expect(searched).toEqual([])
})

// The HaHagana change between Be'er Sheva and Modi'in, from the December 27, 2026 timetable. The rail API lists only
// the last train that makes each connection.
const MODIIN = 400

const toModiin = [
  travel(sunday(418, BEER_SHEVA, HAHAGANA, "14:28", "15:37"), sunday(179, HAHAGANA, MODIIN, "16:07", "16:40")),
  travel(sunday(12, BEER_SHEVA, HAHAGANA, "15:06", "16:31"), sunday(131, HAHAGANA, MODIIN, "16:37", "17:10")),
]
const toHaHagana = [
  travel(sunday(654, BEER_SHEVA, HAHAGANA, "14:12", "15:45")),
  travel(sunday(418, BEER_SHEVA, HAHAGANA, "14:28", "15:37")),
  travel(sunday(656, BEER_SHEVA, HAHAGANA, "14:34", "16:15")),
  travel(sunday(40, BEER_SHEVA, HAHAGANA, "14:40", "16:03")),
  travel(sunday(12, BEER_SHEVA, HAHAGANA, "15:06", "16:31")),
  // Reaches HaHagana with no train on in the rail API's answer.
  travel(sunday(658, BEER_SHEVA, HAHAGANA, "15:12", "16:45")),
]
const fromBeerSheva = { ...search, fromStation: BEER_SHEVA, toStation: MODIIN, date: SUNDAY, hour: "14:30" }

test("adds the earlier trains that make the rail API's connections at HaHagana, one for each", async () => {
  const searched = railApiByPair({ [`${BEER_SHEVA}>${HAHAGANA}`]: toHaHagana })

  const result = await shortcutChanges(fromBeerSheva).addTo({
    result: { travels: toModiin, startFromIndex: 0 },
  } as RailApiGetRoutesResult)
  // The 14:34 makes the same connection as the 14:40, which gets to HaHagana first. The 14:40 misses the 16:07 by a
  // minute: a change takes five.
  expect(trainNumbers(result.result.travels)).toEqual(["654-179", "418-179", "40-131", "12-131"])
  expect(result.result.travels[2]).toMatchObject({ departureTime: `${SUNDAY}T14:40:00`, arrivalTime: `${SUNDAY}T17:10:00` })
  // The travel before the first leaving at 14:30 or later.
  expect(result.result.startFromIndex).toBe(1)
  // Never out of HaHagana: uncached, that search outlasts the time the extra options get.
  expect(searched).toEqual([`${BEER_SHEVA}>${HAHAGANA}`])
})

test("adds the HaHagana change from Modi'in to Be'er Sheva too", async () => {
  const rail = [travel(sunday(180, MODIIN, HAHAGANA, "14:49", "15:17"), sunday(37, HAHAGANA, BEER_SHEVA, "15:23", "16:53"))]
  const searched = railApiByPair({
    [`${MODIIN}>${HAHAGANA}`]: [
      travel(sunday(130, MODIIN, HAHAGANA, "14:19", "14:47")),
      travel(sunday(180, MODIIN, HAHAGANA, "14:49", "15:17")),
    ],
  })
  const asked = { ...fromBeerSheva, fromStation: MODIIN, toStation: BEER_SHEVA }

  const result = await shortcutChanges(asked).addTo({ result: { travels: rail } } as RailApiGetRoutesResult)
  expect(trainNumbers(result.result.travels)).toEqual(["130-37", "180-37"])
  expect(searched).toEqual([`${MODIIN}>${HAHAGANA}`])
})

test("adds a later train that makes a HaHagana connection after midnight", async () => {
  // The rail API offers only the 22:12 for the 00:46 to Modi'in, though the 22:40 makes it too.
  const MONDAY = "2026-12-28"
  const [night, last] = [
    sunday(686, BEER_SHEVA, HAHAGANA, "22:12", "23:50"),
    { ...sunday(56, BEER_SHEVA, HAHAGANA, "22:40", "00:03"), arrivalTime: `${MONDAY}T00:03:00` },
  ]
  const rail = [travel(night, trainOn(MONDAY, 147, HAHAGANA, MODIIN, "00:46", "01:16"))]
  railApiByPair({ [`${BEER_SHEVA}>${HAHAGANA}`]: [travel(night), travel(last)] })

  const result = await shortcutChanges(fromBeerSheva).addTo({ result: { travels: rail } } as RailApiGetRoutesResult)
  expect(trainNumbers(result.result.travels)).toEqual(["686-147", "56-147"])
})

test("a ride lookup keeps the ride's own HaHagana change after a platform change", async () => {
  const onPlatforms = (t: Train, originPlatform: number, destPlatform: number) => ({ ...t, originPlatform, destPlatform })
  // The 14:40 now arrives on the 16:07's own platform, so four minutes are enough and the list joins it to that train.
  const rail = toModiin.map(({ trains: [first, next] }) => travel(first, onPlatforms(next, 3, 1)))
  const first = toHaHagana.map(({ trains: [t] }) => travel(onPlatforms(t, 1, 3)))
  railApiByPair({ [`${BEER_SHEVA}>${MODIIN}`]: rail, [`${BEER_SHEVA}>${HAHAGANA}`]: first })

  const listed = await shortcutChanges(fromBeerSheva).addTo({ result: { travels: rail } } as RailApiGetRoutesResult)
  expect(trainNumbers(listed.result.travels)).toContain("40-179")
  for (const trains of [[40, 131], [654, 179]]) {
    const travels = await searchTravels(BEER_SHEVA, MODIIN, `${SUNDAY}T14:30:00`, "he", { trains })
    expect(trainNumbers(travels)).toContain(trains.join("-"))
  }
})
