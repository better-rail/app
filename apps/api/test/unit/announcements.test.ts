import { afterEach, describe, expect, spyOn, test } from "bun:test"

import type { DayTrips, TripData } from "../../src/requests/gtfs-route-api"
import type { SiriSnapshot, TrainRealtime } from "../../src/siri/types"
import {
  type AnnouncedDisruption,
  type AnnouncementItem,
  type Extraction,
  announcedDisruptionsForLine,
  claudeClient,
  normalizeExtraction,
  userPrompt,
} from "../../src/service-status/extraction"
import { fetchAnnouncements, fetchPopups, fingerprintOf, pollAnnouncements } from "../../src/service-status/announcements"
import type { AnnouncementExtras, AnnouncementsState } from "../../src/service-status/state"
import { type ExtractedUpdate, normalizeUpdates, updatesAt } from "../../src/service-status/updates"
import { RAIL_LINES, corridorOf, railLineById } from "../../src/status/lines"
import { THROUGH_STATIONS } from "../../src/status/through-stations"
import { deriveServiceStatus } from "../../src/status/service-status"
import { type ServiceUpdate, ServiceStatusSnapshotSchema } from "../../src/types/service-status"
import { parseOffsetSec, toEpochMs } from "../../src/utils/gtfs-time"

const DATE = "2026-08-20"
const ts = (clock: string) => toEpochMs(DATE, parseOffsetSec(clock))
const naive = (iso: string) => Date.parse(`${iso}Z`)

const text = (en: string) => ({ he: en, en, ru: en, ar: en })

const extracted = (overrides: Partial<Extraction["disruptions"][number]> = {}): Extraction["disruptions"][number] => ({
  sourceIds: ["u1"],
  kind: "suspension",
  fromStationId: "5800",
  toStationId: "5900",
  stationIds: [],
  lineIds: [],
  windows: [{ from: "2026-08-20T00:01:00", to: "2026-08-23T04:00:00" }],
  reason: text("Infrastructure works"),
  alternatives: [{ mode: "shuttle", free: true, description: text("Free shuttles between the closed stations") }],
  link: "https://www.rail.co.il/?page=ashkelon-200826",
  confidence: "high",
  note: "test",
  ...overrides,
})

const NOW = naive("2026-08-20T09:00:00")

const announcedUpdate = (overrides: Partial<ExtractedUpdate> = {}): ExtractedUpdate => ({
  sourceIds: ["u1"],
  category: "disruption",
  isFault: false,
  title: text("Changes on the coastal line"),
  reason: null,
  summary: text("Binyamina is closed"),
  details: [],
  lineIds: ["1", "2", "3"],
  closedStationIds: [],
  stationIds: [],
  addedStopStationIds: [],
  windows: [{ from: "2026-08-20T00:01:00", to: "2026-08-23T04:00:00" }],
  link: null,
  confidence: "high",
  note: "test",
  ...overrides,
})

describe("normalizeExtraction", () => {
  test("keeps a suspension between two stations a line runs, with its windows in order", () => {
    const [d] = normalizeExtraction(
      {
        disruptions: [
          extracted({
            windows: [
              { from: "2026-08-27T22:00:00", to: "2026-08-30T04:00:00" },
              { from: "2026-08-20T00:01:00", to: "2026-08-23T04:00:00" },
            ],
          }),
        ],
      },
      NOW,
    )
    expect(d).toMatchObject({ kind: "suspension", fromStationId: "5800", toStationId: "5900", lineIds: [] })
    expect(d.windows.map((w) => w.from)).toEqual(["2026-08-20T00:01:00", "2026-08-27T22:00:00"])
    expect(d.id).toMatch(/^announcement:[0-9a-f]{10}$/)
    expect(d.link).toBe("https://www.rail.co.il/?page=ashkelon-200826")
  })

  test("drops what does not fit: unknown stations, no line on the stretch, low confidence, windows over or malformed", () => {
    const kept = normalizeExtraction(
      {
        disruptions: [
          extracted({ fromStationId: "9999" }),
          extracted({ fromStationId: "1600", toStationId: "680" }), // Nahariya – Jerusalem: no line runs it
          extracted({ confidence: "low" }),
          extracted({ windows: [{ from: "2026-08-01T00:00:00", to: "2026-08-02T04:00:00" }] }),
          extracted({ windows: [{ from: "20.8.26 00:01", to: null }] }),
          extracted({ windows: [{ from: "2026-08-23T04:00:00", to: "2026-08-20T00:01:00" }] }),
          extracted({ kind: "skippedStops", stationIds: ["9999"] }),
        ],
      },
      NOW,
    )
    expect(kept).toEqual([])
  })

  test("closed stations keep only known ids, once each, and a bad link is dropped", () => {
    const [d] = normalizeExtraction(
      { disruptions: [extracted({ kind: "skippedStops", stationIds: ["1600", "1500", "1500", "9999"], link: "rail.co.il" })] },
      NOW,
    )
    expect(d).toMatchObject({ kind: "skippedStops", stationIds: ["1600", "1500"] })
    expect(d.link).toBeUndefined()
  })
})

describe("corridorOf", () => {
  test("the through stations sit between the line's calling stations, and are not calling stations", () => {
    for (const line of RAIL_LINES) {
      const calling = new Set(line.stationIds)
      for (const through of THROUGH_STATIONS[line.id]) {
        expect(calling.has(through.after)).toBe(true)
        expect(calling.has(through.stationId)).toBe(false)
      }
      const corridor = corridorOf(line)
      expect(corridor.filter((stop) => stop.calls).map((stop) => stop.stationId)).toEqual(line.stationIds)
      expect(corridor).toHaveLength(line.stationIds.length + THROUGH_STATIONS[line.id].length)
    }
  })

  test("an express line runs through the coastal stations it does not call at", () => {
    // Line 3 (Nahariya – Be'er Sheva) calls at Binyamina and then Herzliya, passing Netanya on the way.
    const ids = corridorOf(railLineById.get("3")!).map((stop) => `${stop.stationId}${stop.calls ? "" : "*"}`)
    expect(ids.slice(ids.indexOf("2800"), ids.indexOf("3500") + 1)).toEqual([
      "2800",
      "2820*",
      "3100*",
      "3300*",
      "3310*",
      "3400*",
      "3500",
    ])
    // Line 2 (Binyamina – Ashkelon) calls everywhere on its track.
    expect(corridorOf(railLineById.get("2")!).every((stop) => stop.calls)).toBe(true)
  })
})

describe("a suspension on a track an express line runs through", () => {
  // Netanya – Tel Aviv Savidor: lines 1, 2 and 7 call at both; lines 3 and 3X run through Netanya; 5, 25 and 6 start south of it.
  const netanya = extracted({ fromStationId: "3300", toStationId: "3700", lineIds: ["1", "2", "5", "25", "3", "3X", "6", "7"] })
  const [announced] = normalizeExtraction({ disruptions: [netanya] }, NOW)

  test("counts for the express lines too, and not for lines found at one end only", () => {
    expect(announced.lineIds).toEqual(["1", "2", "3", "3X", "7"])
  })

  test("takes the express line out from its last call before the closed track", () => {
    const [d] = announcedDisruptionsForLine(railLineById.get("3")!, [announced], NOW)
    expect(d).toMatchObject({
      level: "partSuspended",
      section: { fromStationId: "2800", toStationId: "3700", stationIds: ["2800", "3500", "3600", "3700"] },
    })
    const [d1] = announcedDisruptionsForLine(railLineById.get("1")!, [announced], NOW)
    expect(d1.section).toMatchObject({
      fromStationId: "3300",
      toStationId: "3700",
      stationIds: ["3300", "3400", "3500", "3600", "3700"],
    })
    expect(announcedDisruptionsForLine(railLineById.get("6")!, [announced], NOW)).toEqual([])
  })

  test("a stretch between two run-through stations still places the express line", () => {
    // Netanya – Bet Yehoshu'a: line 3 calls at neither, but its trains run that track.
    const [inner] = normalizeExtraction(
      { disruptions: [extracted({ fromStationId: "3300", toStationId: "3400", lineIds: ["3"] })] },
      NOW,
    )
    expect(inner.lineIds).toEqual(["3"])
    const [d] = announcedDisruptionsForLine(railLineById.get("3")!, [inner], NOW)
    expect(d.section?.stationIds).toEqual(["2800", "3500"])
  })
})

describe("announcedDisruptionsForLine", () => {
  const line2 = railLineById.get("2")!
  const announced = normalizeExtraction({ disruptions: [extracted()] }, NOW)

  test("a suspended stretch flags that part of every line running it", () => {
    const [d] = announcedDisruptionsForLine(line2, announced, NOW)
    expect(d).toMatchObject({
      kind: "suspension",
      level: "partSuspended",
      source: "announcement",
      section: { fromStationId: "5800", toStationId: "5900", stationIds: ["5800", "5900"] },
      trains: [],
      validity: { from: "2026-08-20T00:01:00", to: "2026-08-23T04:00:00" },
    })
    expect(d.reason?.en).toBe("Infrastructure works")
    expect(d.alternatives?.[0]).toMatchObject({ mode: "shuttle", free: true })
    // Line 7 (Hadera West – Jerusalem) does not run Ashdod – Ashkelon.
    expect(announcedDisruptionsForLine(railLineById.get("7")!, announced, NOW)).toEqual([])
  })

  test("the whole corridor suspended makes the line suspended", () => {
    const [first] = line2.stationIds
    const last = line2.stationIds[line2.stationIds.length - 1]
    const whole = normalizeExtraction({ disruptions: [extracted({ fromStationId: first, toStationId: last })] }, NOW)
    expect(announcedDisruptionsForLine(line2, whole, NOW)[0].level).toBe("suspended")
  })

  test("closed stations flag just those stations, on the lines calling there", () => {
    const closed = normalizeExtraction(
      { disruptions: [extracted({ kind: "skippedStops", stationIds: ["1600", "1400", "1820"] })] },
      NOW,
    )
    const [d] = announcedDisruptionsForLine(railLineById.get("1")!, closed, NOW)
    expect(d).toMatchObject({
      kind: "skippedStops",
      level: "minorDelays",
      section: { fromStationId: "1600", toStationId: "1400", stationIds: ["1600", "1400"] },
    })
    expect(announcedDisruptionsForLine(line2, closed, NOW)).toEqual([])
  })

  test("only the named lines that run the stations, and only while a window is in force", () => {
    const restricted = normalizeExtraction({ disruptions: [extracted({ lineIds: ["6", "7", "nope"] })] }, NOW)
    // Line 7 (Hadera West – Jerusalem) does not run Ashdod – Ashkelon: named in vain.
    expect(restricted[0].lineIds).toEqual(["6"])
    expect(announcedDisruptionsForLine(line2, restricted, NOW)).toEqual([])
    // Naming only lines that do not run the stretch is no restriction at all.
    const unnamed = normalizeExtraction({ disruptions: [extracted({ lineIds: ["7"] })] }, NOW)
    expect(unnamed[0].lineIds).toEqual([])
    expect(announcedDisruptionsForLine(line2, unnamed, NOW)).toHaveLength(1)
    expect(announcedDisruptionsForLine(line2, announced, naive("2026-08-19T23:00:00"))).toEqual([])
    expect(announcedDisruptionsForLine(line2, announced, naive("2026-08-23T04:00:00"))).toEqual([])
  })

  test("an open-ended window lasts a day", () => {
    const open = normalizeExtraction({ disruptions: [extracted({ windows: [{ from: "2026-08-20T08:00:00", to: null }] })] }, NOW)
    expect(announcedDisruptionsForLine(line2, open, NOW)[0].validity).toEqual({ from: "2026-08-20T08:00:00", to: null })
    expect(announcedDisruptionsForLine(line2, open, naive("2026-08-21T08:00:00"))).toEqual([])
  })
})

// --- laid over the live status ---------------------------------------------------------

const trip = (trainNumber: number, stops: [number, string][]): TripData => ({
  tripKey: `${DATE}#trip-${trainNumber}`,
  trainNumber,
  routeId: "r",
  stops: stops.map(([railId, clock]) => ({ railId, platform: 1, arrTs: ts(clock), depTs: ts(clock) })),
})

const table = (...trips: TripData[]): DayTrips => new Map(trips.map((t) => [t.tripKey, t]))

const NOW_REAL = Date.parse("2026-08-20T09:00:00+03:00")
const snapshot = (trains: Record<number, Partial<TrainRealtime>>): SiriSnapshot => ({
  updatedAt: NOW_REAL,
  feedId: "1",
  trains: Object.fromEntries(
    Object.entries(trains).map(([n, t]) => [`${DATE}#${n}`, { routeId: "r", latestDelayMin: 0, stations: {}, ...t }]),
  ),
})

// Binyamina – Ashkelon (line 2) between Herzliya and Ashkelon.
const line2Train = (n: number, dep = "08:30") =>
  trip(n, [
    [3500, dep],
    [3700, "08:40"],
    [4900, "08:50"],
    [5000, "09:05"],
    [5200, "09:15"],
    [5800, "09:35"],
    [5900, "09:50"],
  ])

const derive = (trips: DayTrips, snap: SiriSnapshot | null, announced: AnnouncedDisruption[]) =>
  deriveServiceStatus({
    trips,
    snapshot: snap,
    announced,
    announcementsUpdatedAt: "2026-08-20T06:00:00.000Z",
    nowNaiveMs: ts("09:00"),
    nowRealMs: NOW_REAL,
    serviceDate: DATE,
  })

const line = (status: ReturnType<typeof derive>, id: string) => status.lines.find((l) => l.lineId === id)!

describe("deriveServiceStatus with announcements", () => {
  const announced = normalizeExtraction({ disruptions: [extracted()] }, NOW)

  test("an announced suspension explains the live trains ending short, and takes them", () => {
    const status = derive(
      table(line2Train(230), line2Train(232, "08:45")),
      snapshot({ 230: { liveDestRailId: 5800, latestDelayMin: 7 }, 232: { liveDestRailId: 5800, latestDelayMin: 7 } }),
      announced,
    )
    const l2 = line(status, "2")
    expect(l2.level).toBe("partSuspended")
    expect(l2.disruptions.map((d) => [d.kind, d.source])).toEqual([["suspension", "announcement"]])
    // Their delays come along: a train is listed once
    expect(l2.disruptions[0].trains.map((t) => [t.trainNumber, t.status, t.delayMinutes])).toEqual([
      [230, "curtailed", 7],
      [232, "curtailed", 7],
    ])
    expect(l2.disruptions[0].reason?.he).toBe("Infrastructure works")
    expect(status.announcements.updatedAt).toBe("2026-08-20T06:00:00.000Z")
  })

  test("a live disruption outside the announced stretch stays its own", () => {
    const status = derive(
      table(line2Train(230), line2Train(232, "08:45")),
      snapshot({ 230: { cancelled: true }, 232: { latestDelayMin: 0 } }),
      announced,
    )
    const kinds = line(status, "2").disruptions.map((d) => d.kind)
    expect(kinds).toEqual(["suspension", "cancellations"])
  })

  test("an announcement counts even when the live feed is down, and not when nothing is scheduled", () => {
    const jerusalemTrain = trip(704, [
      [3500, "08:30"],
      [680, "09:30"],
    ])
    const noFeed = derive(table(line2Train(230), jerusalemTrain), null, announced)
    expect(line(noFeed, "2").level).toBe("partSuspended")
    expect(line(noFeed, "2").disruptions[0].source).toBe("announcement")
    // Hadera West – Jerusalem has a train but no announcement: unknown, as before.
    expect(line(noFeed, "7").level).toBe("unknown")

    const nothing = derive(table(), snapshot({}), announced)
    expect(line(nothing, "2")).toMatchObject({ level: "noService", disruptions: [] })
  })

  test("without announcements everything is as it was", () => {
    const status = derive(table(line2Train(230)), snapshot({ 230: { latestDelayMin: 2 } }), [])
    expect(line(status, "2")).toMatchObject({ level: "goodService", disruptions: [] })
    expect(status.announcements.updatedAt).toBe("2026-08-20T06:00:00.000Z")
    expect(RAIL_LINES.length).toBe(status.lines.length)
  })
})

// --- the poll --------------------------------------------------------------------------

const item = (id: string, content: string): AnnouncementItem => ({
  id,
  date: "20.08.2026",
  link: null,
  stationIds: [],
  he: { header: `header ${id}`, content },
})

describe("pollAnnouncements", () => {
  test("the fingerprint ignores order and changes with the text", async () => {
    const a = await fingerprintOf([item("1", "x"), item("2", "y")])
    expect(await fingerprintOf([item("2", "y"), item("1", "x")])).toBe(a)
    expect(await fingerprintOf([item("1", "x"), item("2", "z")])).not.toBe(a)
  })

  test("the fingerprint changes with an update's page and a pop-up's period", async () => {
    const a = await fingerprintOf([item("1", "x")])
    expect(await fingerprintOf([{ ...item("1", "x"), details: "Binyamina is closed" }])).not.toBe(a)
    expect(await fingerprintOf([{ ...item("1", "x"), popup: { from: "2026-08-20T08:00:00", to: null } }])).not.toBe(a)
  })

  const extras: AnnouncementExtras = { popups: [], pages: {}, pagesAt: null, pagesFor: null }
  const setup = (items: AnnouncementItem[]) => {
    const calls = { extract: 0, updates: 0 }
    const written: AnnouncementsState[] = []
    const deps = {
      fetch: async () => ({ items, extras }),
      extract: async () => {
        calls.extract += 1
        return { disruptions: [extracted()] }
      },
      extractUpdates: async () => {
        calls.updates += 1
        return { updates: [announcedUpdate()] }
      },
      write: async (state: AnnouncementsState) => {
        written.push(state)
      },
      nowNaiveMs: () => NOW,
      nowReal: () => new Date(NOW_REAL),
    }
    return { calls, written, deps }
  }

  test("the updates carry their own items' stations, even when the disruptions cannot be read", async () => {
    const { deps } = setup([{ ...item("u1", "works"), stationIds: ["3600"] }])
    const first = await pollAnnouncements({ ...deps, previous: async () => null })
    let state: AnnouncementsState | undefined
    const changed = pollAnnouncements({
      ...deps,
      previous: async () => first,
      fetch: async () => ({ items: [{ ...item("u1", "changed"), stationIds: ["3700"] }], extras }),
      extract: async () => {
        throw new Error("refused")
      },
      write: async (written) => void (state = written),
    })
    expect(changed).rejects.toThrow("refused")
    await changed.catch(() => {})
    expect(first.updates?.[0].taggedStationIds).toEqual(["3600"])
    expect(state?.updates?.[0].taggedStationIds).toEqual(["3700"])
  })

  test("an unchanged feed is not read again; a changed one is, and the result stored", async () => {
    const { calls, written, deps } = setup([item("1", "works")])

    const first = await pollAnnouncements({ ...deps, previous: async () => null })
    expect(calls).toEqual({ extract: 1, updates: 1 })
    expect(first.disruptions).toHaveLength(1)
    expect(first.updates).toHaveLength(1)
    expect(first.items).toEqual([{ id: "1", header: "header 1" }])

    const second = await pollAnnouncements({ ...deps, previous: async () => first, nowReal: () => new Date(NOW_REAL + 60_000) })
    expect(calls).toEqual({ extract: 1, updates: 1 })
    expect(second.disruptions).toBe(first.disruptions)
    expect(second.updates).toBe(first.updates)
    expect(second.fetchedAt).not.toBe(first.fetchedAt)
    expect(second.extractedAt).toBe(first.extractedAt)

    await pollAnnouncements({
      ...deps,
      fetch: async () => ({ items: [item("1", "works, changed")], extras }),
      previous: async () => first,
    })
    expect(calls).toEqual({ extract: 2, updates: 2 })
    expect(written).toHaveLength(3)
  })

  test("a reading that fails takes nothing from the other, and is the only one done again", async () => {
    const { calls, written, deps } = setup([item("u1", "works")])
    const failing = () => Promise.reject(new Error("overloaded"))

    await expect(pollAnnouncements({ ...deps, previous: async () => null, extractUpdates: failing })).rejects.toThrow(
      "overloaded",
    )
    expect(written).toHaveLength(1)
    expect(written[0].disruptions).toHaveLength(1)
    expect(written[0].updates).toBeUndefined()

    const both = await pollAnnouncements({ ...deps, previous: async () => written[0] })
    expect(calls).toEqual({ extract: 1, updates: 1 })
    expect(both.updates).toHaveLength(1)

    // The other way round, on a changed feed: the last disruptions stay, still marked as of the old feed
    const changed = { ...deps, fetch: async () => ({ items: [item("u1", "changed")], extras }) }
    await expect(pollAnnouncements({ ...changed, previous: async () => both, extract: failing })).rejects.toThrow("overloaded")
    expect(written[2]).toMatchObject({ fingerprint: both.fingerprint, disruptions: both.disruptions })
    await pollAnnouncements({ ...changed, previous: async () => written[2] })
    expect(calls).toEqual({ extract: 2, updates: 2 })

    // An update taken down goes, even when the feed cannot be read again
    const gone = { ...deps, fetch: async () => ({ items: [item("u2", "other")], extras }), extractUpdates: failing }
    await expect(pollAnnouncements({ ...gone, previous: async () => both })).rejects.toThrow("overloaded")
    expect(written.at(-1)?.updates).toEqual([])
  })

  const overloaded = () => Promise.reject(new Error("overloaded"))
  const read = (deps: ReturnType<typeof setup>["deps"], previous: AnnouncementsState | null, more: object = {}) =>
    pollAnnouncements({ ...deps, previous: async () => previous, ...more })

  test("the updates are stored also when the first reading of the disruptions fails, but not when both do", async () => {
    const { calls, written, deps } = setup([item("u1", "works")])
    await expect(read(deps, null, { extract: overloaded, extractUpdates: overloaded })).rejects.toThrow("overloaded")
    expect(written).toEqual([])

    await expect(read(deps, null, { extract: overloaded })).rejects.toThrow("overloaded")
    expect(written[0]).toMatchObject({ disruptions: [], updates: [{ sourceIds: ["u1"] }] })
    expect((await read(deps, written[0])).disruptions).toHaveLength(1)
    expect(calls).toEqual({ extract: 1, updates: 1 })
  })

  test("what went with an announcement that could not be read again comes back with it", async () => {
    const { calls, written, deps } = setup([item("u1", "works")])
    const first = await read(deps, null)
    const without = {
      fetch: async () => ({ items: [item("u2", "other")], extras }),
      extract: overloaded,
      extractUpdates: overloaded,
    }
    await expect(read(deps, first, without)).rejects.toThrow("overloaded")
    expect(written.at(-1)).toMatchObject({ disruptions: [], updates: [] })

    const back = await read(deps, written.at(-1)!)
    expect([back.disruptions.length, back.updates?.length]).toEqual([1, 1])
    expect(calls).toEqual({ extract: 2, updates: 2 })
  })

  test("a reading does not stand in for failing ones for ever", async () => {
    const { written, deps } = setup([item("u1", "works")])
    const first = await read(deps, null)
    const failing = (days: number) => ({
      fetch: async () => ({ items: [item("u1", "changed")], extras }),
      extract: overloaded,
      extractUpdates: overloaded,
      nowReal: () => new Date(NOW_REAL + days * 24 * 60 * 60_000),
    })
    await expect(read(deps, first, failing(2))).rejects.toThrow("overloaded")
    expect(written.at(-1)).toMatchObject({ disruptions: first.disruptions, updates: first.updates })
    await expect(read(deps, written.at(-1)!, failing(4))).rejects.toThrow("overloaded")
    expect(written.at(-1)).toMatchObject({ disruptions: [], updates: [] })
  })

  test("a link is one of the announcement's, whatever the model wrote", async () => {
    const link = "https://www.rail.co.il/?page=works"
    const links = async (written: string | null, items: AnnouncementItem[]) => {
      const { deps } = setup(items)
      const state = await read(deps, null, {
        extract: async () => ({ disruptions: [extracted({ link: written })] }),
        extractUpdates: async () => ({ updates: [announcedUpdate({ link: written })] }),
      })
      return [state.disruptions[0].link, state.updates?.[0].link]
    }
    const mine = { ...item("u1", "works"), link }
    expect(await links(link, [mine])).toEqual([link, link])
    expect(await links("https://evil.test/", [mine])).toEqual([link, link])
    expect(await links("https://evil.test/", [item("u1", "works"), { ...mine, id: "u2" }])).toEqual([undefined, undefined])
    expect(await links(null, [mine])).toEqual([undefined, undefined])
  })
})

// --- what is fetched -------------------------------------------------------------------

describe("fetchAnnouncements", () => {
  const LINK = "https://www.rail.co.il?page=binyamina-080127"
  const update = (overrides: object = {}) => ({
    updateId: "u1",
    date: "01.01.2026",
    updateHeader: "שינויים בקו החוף",
    updateContent: "יחולו שינויים",
    updateLink: LINK,
    stations: [],
    ...overrides,
  })
  const element = (contentTypeAlias: string, rest: object) => ({ contentTypeAlias, ...rest })
  const contents = {
    railWeb: {
      contents: [
        { contentTypeAlias: "home" },
        {
          contentTypeAlias: "updates",
          updates: [
            {
              id: "u1",
              updatePage: {
                isNotPublishedPage: false,
                elements: [
                  element("richTextEditor", { text: "<p>תחנת <strong>בנימינה</strong> תיסגר</p><ul><li>קו 1</li></ul>" }),
                  element("titleAndDescription", { title: { text: "היסעים" }, description: "<p>ללא&nbsp;עלות</p>" }),
                  element("row", { imagesAndLinks: [] }),
                ],
              },
            },
            { id: "over", updatePage: { elements: [element("richTextEditor", { text: "ישן" })] } },
          ],
        },
      ],
    },
  }
  const popup = {
    id: 1128,
    title: "שינויים בתנועת הרכבות",
    messageBody: '<p>עקב תקלה</p><a href="https://www.rail.co.il/?a=1&amp;b=2">כאן</a>',
    startDate: "2020-12-30T07:08:07.743",
    endDate: "2099-12-30T13:00:00",
  }

  const saved = { url: process.env.RAIL_URL, key: process.env.RAIL_API_KEY }
  let spy: { mockRestore: () => void } | undefined
  afterEach(() => {
    spy?.mockRestore()
    for (const [name, value] of [
      ["RAIL_URL", saved.url],
      ["RAIL_API_KEY", saved.key],
    ] as const)
      if (value === undefined) delete process.env[name]
      else process.env[name] = value
  })

  /** Answers each endpoint with `answers`' entry for it, 404 where there is none; returns the paths asked for. */
  const serve = (answers: { he?: object[]; en?: object[]; pages?: object; popups?: object[] }): string[] => {
    process.env.RAIL_URL = "https://rail.test"
    process.env.RAIL_API_KEY = "key"
    const asked: string[] = []
    spy = spyOn(globalThis, "fetch").mockImplementation((async (input: RequestInfo | URL) => {
      const url = String(input instanceof Request ? input.url : input)
      asked.push(url)
      const body = url.includes("PopUpMessages")
        ? answers.popups && { result: answers.popups }
        : url.includes("GetUmbracoContents")
          ? answers.pages
          : { result: (url.includes("LanguageId=English") ? answers.en : answers.he) ?? [] }
      return body ? Response.json(body) : new Response(null, { status: 404 })
    }) as unknown as typeof fetch)
    return asked
  }

  test("an update comes with the text of its page, and the pop-ups with theirs", async () => {
    serve({ he: [update()], pages: contents, popups: [popup, { ...popup, id: 1, endDate: "2020-12-30T13:00:00" }] })
    const { items, extras } = await fetchAnnouncements()
    expect(items).toHaveLength(2)
    expect(items[0]).toMatchObject({ id: "u1", link: LINK, details: "תחנת בנימינה תיסגר\n\nקו 1\n\nהיסעים\n\nללא עלות" })
    expect(items[1]).toMatchObject({
      id: "popup-1128",
      link: "https://www.rail.co.il/?a=1&b=2",
      popup: { from: "2020-12-30T07:08:07", to: "2099-12-30T13:00:00" },
    })
    expect(Object.keys(extras.pages)).toEqual(["u1"])
    expect(userPrompt(items)).toContain("page: תחנת בנימינה תיסגר")
  })

  test("a pop-up that does not say since when is the same one at the next poll", async () => {
    serve({ he: [], pages: contents, popups: [{ ...popup, startDate: null }] })
    const [first, second] = [await fetchPopups(NOW), await fetchPopups(NOW + 60_000)]
    expect(first[0].popup?.from).toBeNull()
    expect(await fingerprintOf(second)).toBe(await fingerprintOf(first))
    expect(userPrompt(first)).toContain("shown: from now to 2099-12-30T13:00:00")
  })

  test("the English of a page's last use is left out", async () => {
    const en = { updateHeader: "Closure of Atlit Station", updateContent: "19.9.25" }
    serve({
      he: [update(), update({ updateId: "u2" })],
      en: [update({ ...en, updateLink: "https://www.rail.co.il?page=atlit-190925" }), update({ ...en, updateId: "u2" })],
      pages: contents,
      popups: [],
    })
    const { items } = await fetchAnnouncements()
    expect(items.map((i) => i.en?.header)).toEqual([undefined, "Closure of Atlit Station"])
  })

  test("pages and pop-ups that cannot be fetched are stood in for by the last ones", async () => {
    serve({ he: [update()], pages: contents, popups: [popup] })
    const first = await fetchAnnouncements()
    spy?.mockRestore()

    // Another update in the feed, so the pages are asked for again
    serve({ he: [update(), update({ updateId: "u2" })] })
    const { items } = await fetchAnnouncements(first.extras)
    expect(items.map((i) => [i.id, Boolean(i.details)])).toEqual([
      ["u1", true],
      ["u2", false],
      ["popup-1128", false],
    ])
    spy?.mockRestore()

    // The same update about the next works: the last ones' page is not its own
    serve({ he: [update({ updateContent: "עבודות אחרות" })] })
    const reused = await fetchAnnouncements(first.extras)
    expect(reused.items[0].details).toBeUndefined()
    expect(reused.extras).toMatchObject({ pages: {}, pagesFor: {} })
    spy?.mockRestore()

    serve({ he: [update()] })
    expect((await fetchAnnouncements()).items.map((i) => [i.id, i.details])).toEqual([["u1", undefined]])
  })

  test("a pop-up with no end outlives a failed request, but not for long", async () => {
    serve({ he: [update()], pages: contents, popups: [{ ...popup, endDate: null }] })
    const { extras } = await fetchAnnouncements()
    spy?.mockRestore()

    serve({ he: [update()], pages: contents })
    const ids = async (popupsAt: string | undefined) => (await fetchAnnouncements({ ...extras, popupsAt })).items.map((i) => i.id)
    expect(await ids(extras.popupsAt)).toEqual(["u1", "popup-1128"])
    // Failing again counts from the last time they were there
    expect((await fetchAnnouncements(extras)).extras.popupsAt).toBe(extras.popupsAt)
    expect(await ids(new Date(Date.now() - 61 * 60_000).toISOString())).toEqual(["u1"])
    expect(await ids(undefined)).toEqual(["u1"])
    spy?.mockRestore()

    serve({ he: [update()], pages: contents, popups: [] })
    expect((await fetchAnnouncements(extras)).items.map((i) => i.id)).toEqual(["u1"])
  })

  test("the pages are not fetched again for the same feed, until they are old", async () => {
    const asked = serve({ he: [update()], pages: contents, popups: [] })
    const pageFetches = () => asked.filter((url) => url.includes("GetUmbracoContents")).length
    const { extras } = await fetchAnnouncements()
    const again = await fetchAnnouncements(extras)
    expect(pageFetches()).toBe(1)
    expect(again.items[0].details).toBeTruthy()
    await fetchAnnouncements({ ...extras, pagesAt: new Date(Date.now() - 31 * 60_000).toISOString() })
    expect(pageFetches()).toBe(2)
  })
})

// --- the Updates tab -------------------------------------------------------------------

describe("normalizeUpdates", () => {
  test("keeps catalogue ids only, and only full texts and links", () => {
    const [u] = normalizeUpdates(
      {
        updates: [
          announcedUpdate({
            lineIds: ["3", "1", "99"],
            details: [text("Shuttles are free"), { ...text("Half"), ru: "" }],
            link: "rail.co.il",
          }),
        ],
      },
      NOW,
    )
    expect(u).toMatchObject({ lineIds: ["1", "3"], details: [text("Shuttles are free")] })
    expect(u.link).toBeUndefined()
  })

  test("drops what is over, unsure or untranslated, and keeps an old change with no end", () => {
    const kept = normalizeUpdates(
      {
        updates: [
          announcedUpdate({ windows: [{ from: "2026-08-01T00:00:00", to: "2026-08-02T04:00:00" }] }),
          announcedUpdate({ confidence: "low" }),
          announcedUpdate({ windows: [{ from: "2026-13-40T00:00:00", to: null }] }),
          announcedUpdate({ windows: [{ from: "2026-08-20T00:00:00", to: "2026-09-31T04:00:00" }] }),
          announcedUpdate({ summary: { ...text("x"), ar: " " } }),
          announcedUpdate({ category: "station", windows: [{ from: "2026-05-01T00:00:00", to: null }] }),
        ],
      },
      NOW,
    )
    expect(kept.map((u) => u.category)).toEqual(["station"])
  })

  test("says why without Israel Railways' praise, and nothing when that was all", () => {
    const reasonOf = (reason: ExtractedUpdate["reason"]) =>
      normalizeUpdates({ updates: [announcedUpdate({ reason })] }, NOW)[0].reason
    const praised = { ...text("Life-saving infrastructure works"), he: "עבודות תשתית מצילות חיים" }
    expect(reasonOf(praised)).toMatchObject({ he: "עבודות תשתית", en: "Infrastructure works" })
    expect(reasonOf({ ...text("For better service"), he: "עבור שיפור השירות הרכבתי" })).toBeUndefined()
    expect(reasonOf(null)).toBeUndefined()
  })

  test("a change that does not say since when is the same one at every reading", () => {
    const read = (now: number) =>
      normalizeUpdates({ updates: [announcedUpdate({ category: "service", windows: [{ from: null, to: null }] })] }, now)
    expect(read(NOW)).toMatchObject([{ windows: [{ from: null, to: null }] }])
    expect(read(naive("2026-09-20T09:00:00"))[0].id).toBe(read(NOW)[0].id)
    // Over all the same, once its end is
    const ended = { updates: [announcedUpdate({ windows: [{ from: null, to: "2026-08-20T04:00:00" }] })] }
    expect(normalizeUpdates(ended, NOW)).toEqual([])
  })

  test("a station's closed path is news with a date only", () => {
    const kept = (from: string | null, to: string | null) =>
      normalizeUpdates({ updates: [announcedUpdate({ category: "station", windows: [{ from, to }] })] }, NOW).length
    expect(kept(null, null)).toBe(0)
    expect(kept("2026-05-01T00:00:00", null)).toBe(1)
    expect(kept(null, "2026-08-23T04:00:00")).toBe(1)
    // A fault is news without one, however it is worded
    const lift = announcedUpdate({ category: "station", isFault: true, windows: [{ from: null, to: null }] })
    expect(normalizeUpdates({ updates: [lift] }, NOW)).toHaveLength(1)
  })

  test("two updates out of one announcement have ids of their own", () => {
    const ids = normalizeUpdates({ updates: [announcedUpdate(), announcedUpdate()] }, NOW).map((u) => u.id)
    expect(new Set(ids).size).toBe(2)
    // Each keeps its own when they come in another order
    const idOf = (order: string[][]) =>
      Object.fromEntries(
        normalizeUpdates({ updates: order.map((lineIds) => announcedUpdate({ lineIds })) }, NOW).map((u) => [u.lineIds[0], u.id]),
      )
    expect(idOf([["6"], ["1"], ["9"]])).toEqual(idOf([["9"], ["6"], ["1"]]))
  })
})

describe("updatesAt", () => {
  const at = (updates: ExtractedUpdate[], announced: AnnouncedDisruption[] = [], now = NOW) =>
    updatesAt(normalizeUpdates({ updates }, NOW), announced, now)
  const titled = (en: string, from: string | null, to: string | null, more: Partial<ExtractedUpdate> = {}) =>
    announcedUpdate({ title: text(en), windows: [{ from, to }], ...more })

  test("what is in force first, the latest on top, then what is coming by date", () => {
    const updates = at([
      titled("next week", "2026-08-27T22:00:00", "2026-08-30T04:00:00"),
      titled("tomorrow", "2026-08-21T00:00:00", "2026-08-22T04:00:00"),
      titled("who knows", null, null, { category: "service" }),
      titled("fault", null, null, { isFault: true }),
      titled("since May", "2026-05-01T00:00:00", null, { category: "station" }),
      titled("today", "2026-08-20T08:00:00", "2026-08-20T12:00:00"),
    ])
    expect(updates.map((u) => [u.title.en, u.status])).toEqual([
      ["fault", "current"],
      ["today", "current"],
      ["since May", "current"],
      ["who knows", "current"],
      ["tomorrow", "upcoming"],
      ["next week", "upcoming"],
    ])
  })

  test("an hour is told apart as given only where the announcement gives it", () => {
    const line2 = railLineById.get("2")!
    const validity = (window: Partial<ExtractedUpdate["windows"][number]>) => {
      const windows = [
        { from: "2026-08-20T22:00:00", to: "2026-08-23T04:00:00", fromTimeGiven: false, toTimeGiven: false, ...window },
      ]
      const [announced] = normalizeExtraction({ disruptions: [extracted({ windows })] }, NOW)
      const [disruption] = announcedDisruptionsForLine(line2, [announced], naive("2026-08-21T09:00:00"))
      const [update] = at([announcedUpdate({ windows })])
      expect(disruption.validity).toEqual(update.validity as typeof disruption.validity)
      return update.validity
    }
    const period = { from: "2026-08-20T22:00:00", to: "2026-08-23T04:00:00" }
    expect(validity({})).toEqual(period)
    expect(validity({ fromTimeGiven: true })).toEqual({ ...period, fromTimeGiven: true })
    expect(validity({ toTimeGiven: true })).toEqual({ ...period, toTimeGiven: true })
    // There is no hour to give
    expect(validity({ to: null, toTimeGiven: true })).toEqual({ ...period, to: null })
  })

  test("an update without a reason has the one of the disruption it is about", () => {
    const announced = normalizeExtraction({ disruptions: [extracted({ reason: text("Line 431 works") })] }, NOW)
    const own = text("Fire near the track")
    expect(at([announcedUpdate({ lineIds: ["2"] })], announced)[0].reason?.en).toBe("Line 431 works")
    expect(at([announcedUpdate({ lineIds: ["2"], reason: own })], announced)[0].reason?.en).toBe("Fire near the track")
    expect(at([announcedUpdate({ lineIds: ["2"], sourceIds: ["other"] })], announced)[0].reason).toBeUndefined()
  })

  test("recurring works show the weekend they are in, or the next", () => {
    const weekends = announcedUpdate({
      windows: [
        { from: "2026-08-20T22:00:00", to: "2026-08-23T04:00:00" },
        { from: "2026-08-27T22:00:00", to: "2026-08-30T04:00:00" },
      ],
    })
    const seen = (now: string) => at([weekends], [], naive(now)).map((u) => [u.status, u.validity.from])
    expect(seen("2026-08-21T10:00:00")).toEqual([["current", "2026-08-20T22:00:00"]])
    expect(seen("2026-08-24T10:00:00")).toEqual([["upcoming", "2026-08-27T22:00:00"]])
    expect(seen("2026-08-30T04:00:00")).toEqual([])
  })

  test("prominent only while in force, bad for service, and on no line", () => {
    const fault = titled("fault", "2026-08-20T08:00:00", "2026-08-20T12:00:00")
    const prominent = (u: ExtractedUpdate, announced: AnnouncedDisruption[] = [], now = NOW) =>
      at([u], announced, now)[0].prominent
    expect(prominent(fault)).toBe(true)
    expect(prominent({ ...fault, category: "service" })).toBe(false)
    expect(prominent(titled("later", "2026-08-21T08:00:00", null))).toBe(false)
    // A disruption from the same announcement is on the lines now
    expect(prominent(fault, normalizeExtraction({ disruptions: [extracted()] }, NOW))).toBe(false)
    // …but not when it only starts later
    const later = extracted({ windows: [{ from: "2026-08-27T22:00:00", to: "2026-08-30T04:00:00" }] })
    expect(prominent(fault, normalizeExtraction({ disruptions: [later] }, NOW))).toBe(true)
    // One announcement with a fault everywhere and works on a line: the works are on the map, the fault is not
    const both = at(
      [
        { ...fault, lineIds: [] },
        titled("works", "2026-08-20T08:00:00", "2026-08-20T12:00:00", { lineIds: ["6", "7", "8", "9"] }),
      ],
      normalizeExtraction({ disruptions: [extracted()] }, NOW),
    )
    const [everywhere, works] = ["fault", "works"].map((title) => both.find((u) => u.title.en === title)!)
    expect(everywhere).toMatchObject({ prominent: true, lineIds: [], closures: [] })
    expect(works.prominent).toBe(false)
    expect(works.closures.length).toBeGreaterThan(0)
    // With no end, for a day; it stays in the list
    const open = titled("open", "2026-08-20T08:00:00", null)
    expect(prominent(open)).toBe(true)
    expect(prominent(open, [], naive("2026-08-21T09:00:00"))).toBe(false)
    // With no dates at all, for as long as it is announced, unless the lines show it
    const undated = titled("undated", null, null, { isFault: true })
    expect(prominent(undated)).toBe(true)
    expect(prominent(undated, [], naive("2026-08-21T09:00:00"))).toBe(true)
    expect(prominent(undated, normalizeExtraction({ disruptions: [extracted()] }, NOW))).toBe(false)
    expect(prominent({ ...undated, isFault: false })).toBe(false)
  })

  test("a fault is prominent unless a line shows that very one", () => {
    const announced = normalizeExtraction({ disruptions: [extracted()] }, NOW)
    const prominent = (isFault: boolean, isOneFeed: boolean, onLines?: string[]) =>
      updatesAt(
        normalizeUpdates({ updates: [announcedUpdate({ isFault })] }, NOW),
        announced,
        NOW,
        isOneFeed,
        onLines && new Set(onLines),
      )[0].prominent
    expect(prominent(true, true, [announced[0].id])).toBe(false)
    // At night, no line has trains to show it by; works can wait for the morning
    expect(prominent(true, true, [])).toBe(true)
    expect(prominent(false, true, [])).toBe(false)
    // What the lines show may be what the announcement was about before
    expect(prominent(true, false, [announced[0].id])).toBe(true)
    expect(prominent(false, false, [announced[0].id])).toBe(false)
    // And as the snapshot has it, with no trains at all
    const status = deriveServiceStatus({
      trips: table(),
      snapshot: snapshot({}),
      announced,
      updates: normalizeUpdates({ updates: [announcedUpdate({ isFault: true })] }, NOW),
      nowNaiveMs: ts("09:00"),
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
    })
    expect(status.lines.every((l) => l.disruptions.length === 0)).toBe(true)
    expect(status.updates?.[0].prominent).toBe(true)
  })

  test("says which stations it is for, and what it was read from", () => {
    const announced = normalizeExtraction({ disruptions: [extracted()] }, NOW)
    const [u] = at([announcedUpdate({ lineIds: [], stationIds: ["3700", "nowhere"], closedStationIds: ["2800"] })], announced)
    expect(u.stationIds).toEqual(expect.arrayContaining(["3700", "2800", "5800", "5900"]))
    expect(u.stationIds).not.toContain("nowhere")
    expect(new Set(u.stationIds).size).toBe(u.stationIds.length)
    expect(u.noticeIds).toEqual(["u1"])
  })

  test("stands in for an announcement only when it is all told, as it is now", () => {
    const two = [announcedUpdate({ sourceIds: ["u1", "u2"] }), announcedUpdate({ sourceIds: ["u1"], confidence: "low" })]
    const updates = normalizeUpdates({ updates: two }, NOW)
    expect(updatesAt(updates, [], NOW)[0].noticeIds).toEqual(["u2"])
    expect(updatesAt(updates, [], NOW, false)[0].noticeIds).toEqual([])
  })

  test("a reading kept from before there were stations still shows", () => {
    const [old] = normalizeUpdates({ updates: [announcedUpdate()] }, NOW)
    const { stationIds: _, addedStopStationIds: __, ...before } = old
    expect(updatesAt([before], [], NOW)).toMatchObject([{ stationIds: [], details: [] }])
  })

  describe("on the map", () => {
    const windows = [{ from: "2026-08-20T00:00:00", to: "2026-08-21T04:00:00" }]
    const cut = (
      fromStationId: string,
      toStationId: string,
      lineId: string,
      more: Partial<Extraction["disruptions"][number]> = {},
    ) => extracted({ fromStationId, toStationId, lineIds: [lineId], windows, ...more })
    const works = [cut("3100", "2300", "1"), cut("3500", "2300", "3"), cut("3100", "2800", "2")]
    const shown = (u: Partial<ExtractedUpdate>, disruptions = works) =>
      at([announcedUpdate({ windows, ...u })], normalizeExtraction({ disruptions }, NOW))[0]
    const ends = (u: ServiceUpdate) =>
      u.closures.map((c) => [c.lineId, ...[c.section.fromStationId, c.section.toStationId].sort()])

    test("an update has the stretches its announcement cuts, on its lines, and its closed stations", () => {
      const u = shown({ lineIds: ["1", "2"], closedStationIds: ["2800", "2820", "2800", "99"] })
      expect(u.lineIds).toEqual(["1", "2"])
      expect(ends(u)).toEqual([
        ["1", "2300", "3100"],
        ["2", "2800", "3100"],
      ])
      expect(u.closedStationIds).toEqual(["2800", "2820"])
    })

    test("one that names no line has the lines that are cut, or that call at a closed station", () => {
      expect(shown({ lineIds: [] }).lineIds).toEqual(["1", "2", "3"])
      const skipped = extracted({
        kind: "skippedStops",
        fromStationId: null,
        toStationId: null,
        stationIds: ["2820"],
        lineIds: ["2"],
        windows,
      })
      const u = shown({ lineIds: [] }, [skipped])
      expect([u.closures, u.closedStationIds]).toEqual([[], ["2820"]])
      expect(u.lineIds).toContain("2")
    })

    test("nothing of another announcement, another weekend, or for a change at a station", () => {
      const later = [{ from: "2026-08-27T22:00:00", to: "2026-08-30T04:00:00" }]
      expect(
        shown(
          {},
          works.map((d) => ({ ...d, sourceIds: ["other"] })),
        ).closures,
      ).toEqual([])
      expect(
        shown(
          {},
          works.map((d) => ({ ...d, windows: later })),
        ).closures,
      ).toEqual([])
      expect(shown({ category: "station", lineIds: [] })).toMatchObject({ lineIds: [], closures: [], closedStationIds: [] })
    })
  })

  test("no stretches out of an older reading of the disruptions", () => {
    const updates = normalizeUpdates({ updates: [announcedUpdate({ closedStationIds: ["2800"] })] }, NOW)
    const works = normalizeExtraction(
      { disruptions: [extracted({ fromStationId: "3100", toStationId: "2300", lineIds: ["1"] })] },
      NOW,
    )
    expect(updatesAt(updates, works, NOW)[0].closures).toHaveLength(1)
    expect(updatesAt(updates, works, NOW, false)[0]).toMatchObject({ closures: [], closedStationIds: ["2800"] })
  })

  test("the snapshot lists them", () => {
    const status = deriveServiceStatus({
      trips: table(line2Train(230)),
      snapshot: null,
      updates: normalizeUpdates({ updates: [announcedUpdate()] }, NOW),
      nowNaiveMs: NOW,
      nowRealMs: NOW_REAL,
      serviceDate: DATE,
    })
    expect(status.updates).toMatchObject([{ status: "current", prominent: true, lineIds: ["1", "2", "3"] }])
    expect(ServiceStatusSnapshotSchema.safeParse(status).error).toBeUndefined()
  })
})

// The works of 8.1.27 around Binyamina, as their page lists them (one line each, cut at different stations)
test("works listed line by line cut each line at its own stations", () => {
  const windows = [{ from: "2026-08-20T00:00:00", to: "2026-08-21T04:00:00" }]
  const cut = (fromStationId: string, toStationId: string, lineId: string) =>
    extracted({ fromStationId, toStationId, lineIds: [lineId], windows })
  const announced = normalizeExtraction(
    { disruptions: [cut("3100", "2300", "1"), cut("3500", "2300", "3"), cut("3100", "2800", "2")] },
    NOW,
  )
  const ends = (id: "1" | "2" | "3") =>
    announcedDisruptionsForLine(railLineById.get(id)!, announced, NOW).map((d) =>
      [d.section?.fromStationId, d.section?.toStationId].sort(),
    )
  expect(announced).toHaveLength(3)
  expect(ends("1")).toEqual([["2300", "3100"]])
  expect(ends("3")).toEqual([["2300", "3500"]])
  expect(ends("2")).toEqual([["2800", "3100"]])
})

test("claudeClient goes through the binding only when there is no key", async () => {
  const reply = async () => Response.json({ data: [], has_more: false })
  const direct = spyOn(globalThis, "fetch").mockImplementation(reply as unknown as typeof fetch)
  const binding = { fetch: reply as unknown as typeof fetch }
  const bound = spyOn(binding, "fetch")
  try {
    await claudeClient("", binding).models.list()
    expect([bound.mock.calls.length, direct.mock.calls.length]).toEqual([1, 0])

    await claudeClient("test-key", binding).models.list()
    expect([bound.mock.calls.length, direct.mock.calls.length]).toEqual([1, 1])
  } finally {
    direct.mockRestore()
  }
})
