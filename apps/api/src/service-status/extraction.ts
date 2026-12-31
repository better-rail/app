/**
 * extraction.ts — Israel Railways' service updates, read by an LLM into the
 * status schema.
 *
 * The updates are prose ("due to life-saving infrastructure works near Zevulun,
 * on Thursday–Saturday 20–22.8.26 the stations Nahariya, Akko, … will be closed;
 * free shuttles will run"). The model turns each into structured disruptions:
 * what kind, which stations, when, why, and what Israel Railways offers instead.
 * Everything it returns is then checked against the line catalogue here, so a
 * misread station id or an impossible window never reaches the map. A suspended
 * stretch counts for every line whose track it is on, the express lines that run
 * through its stations without stopping included (`corridorOf`).
 *
 * What passengers read about the same updates, one by one, is updates.ts.
 *
 * Two halves, so the tests can run without a model:
 * - `extractDisruptions` builds the prompt and calls Claude (structured output);
 * - `normalizeExtraction` and `announcedDisruptionsForLine` are pure.
 */
import Anthropic from "@anthropic-ai/sdk"
import { betaZodOutputFormat } from "@anthropic-ai/sdk/helpers/beta/zod"
// The SDK's zod helper takes zod 4 schemas; the rest of the Worker is on the zod 3 API.
import { z } from "zod/v4"

import { config } from "../config"
import { stations } from "../data/stations"
import { logNames, logger } from "../logs"
import { claudeBinding } from "../runtime"
import {
  type Disruption,
  type DisruptionSection,
  type LocalizedText,
  type ServiceStatusLevel,
  TRANSPORT_MODES,
  type TravelAlternative,
} from "../types/service-status"
import { RAIL_LINES, type RailLineDefinition, type RailLineId, corridorOf } from "../status/lines"
import { REASON_PROMPT, meaningfulReason } from "./reasons"

// --- what the model is given ---------------------------------------------------------

/** One Israel Railways update, in Hebrew (the canonical text) and English when the API has it. */
export type AnnouncementItem = {
  id: string
  /** As the API dates it, "DD.MM.YYYY" — unreliable (a template date, often), given to the model as a hint only. */
  date: string
  link: string | null
  /** Stations the API tags the update with; usually empty. */
  stationIds: string[]
  he: { header: string; content: string }
  en?: { header: string; content: string }
  /** The text of its page on Israel Railways' site (Hebrew), where the stations, lines and times usually are. */
  details?: string
  /** Set for a pop-up of its site's home page rather than a service update: the period it is shown (naive wall-clock). */
  popup?: { from: string | null; to: string | null }
}

// --- what the model returns ------------------------------------------------------------

/** Kinds an announcement can be read as; delays, cancellations and curtailments stay realtime's. */
export const ANNOUNCED_KINDS = ["suspension", "skippedStops"] as const

export type AnnouncedKind = (typeof ANNOUNCED_KINDS)[number]

// Strict structured output: every field required, `null` where there is nothing to say.
// The four languages, as types/service-status.ts LocalizedTextSchema has them (zod 4 here, see the import).
export const LocalizedTextSchema = z.object({
  he: z.string(),
  en: z.string(),
  ru: z.string(),
  ar: z.string(),
})

const NaiveIsoDescription = 'Israel local wall-clock time as "YYYY-MM-DDTHH:MM:SS", no timezone'

export const WindowSchema = z.object({
  from: z.string().describe(`When the disruption starts. ${NaiveIsoDescription}.`),
  to: z
    .string()
    .nullable()
    .describe(`When service resumes. ${NaiveIsoDescription}. null only when the update gives no end at all.`),
  fromTimeGiven: z
    .boolean()
    .describe('true when the text itself states the hour of "from"; false when only a day or a part of a day is given.'),
  toTimeGiven: z.boolean().describe('The same for "to".'),
})

const ExtractedAlternativeSchema = z.object({
  mode: z.enum(TRANSPORT_MODES).describe("shuttle = Israel Railways' own replacement buses (היסעים); bus = public bus lines"),
  free: z.boolean().describe("true when the update says it costs nothing (ללא עלות)"),
  description: LocalizedTextSchema.describe("One short sentence: what runs, between where. Same meaning in every language."),
})

const ExtractedDisruptionSchema = z.object({
  sourceIds: z.array(z.string()).describe("ids of every update this disruption comes from"),
  kind: z.enum(ANNOUNCED_KINDS),
  fromStationId: z.string().nullable().describe("suspension: one end of the stretch with no trains (catalogue station id)"),
  toStationId: z.string().nullable().describe("suspension: the other end of the stretch (catalogue station id)"),
  stationIds: z.array(z.string()).describe("skippedStops: the closed stations trains pass without stopping (catalogue ids)"),
  lineIds: z
    .array(z.string())
    .describe(
      "Every catalogue line the disruption affects, from the STATIONS index (lines calling at the stations), minus lines the update says run normally. Never empty.",
    ),
  windows: z.array(WindowSchema).describe("Every period it is in force; one per weekend for recurring works."),
  reason: LocalizedTextSchema.nullable().describe(
    "Why, as a label of a few words in all four languages; null when no cause is given.",
  ),
  alternatives: z.array(ExtractedAlternativeSchema),
  link: z.string().nullable().describe("The update's link, when it has one."),
  confidence: z.enum(["high", "medium", "low"]),
  note: z.string().describe("One line in English on how it was read, for the logs."),
})

export const ExtractionSchema = z.object({
  disruptions: z.array(ExtractedDisruptionSchema),
})

export type ExtractedDisruption = z.infer<typeof ExtractedDisruptionSchema>
export type Extraction = z.infer<typeof ExtractionSchema>

// --- what the status derivation keeps --------------------------------------------------

/**
 * Whether Israel Railways gave the hour of either end, or only a day ("מוצ"ש") whose hour is our convention. Missing from
 * the readings before there was one, which goes for not.
 */
type GivenTimes = { fromTimeGiven?: boolean; toTimeGiven?: boolean }

export type AnnouncedWindow = { from: string; to: string | null } & GivenTimes

/** That of a change in the Updates tab, which may be in force with nothing said of since when. */
export type UpdateWindow = { from: string | null; to: string | null } & GivenTimes

/** The window as the status schema has it. */
export const validityOf = <W extends UpdateWindow>({ from, to, fromTimeGiven, toTimeGiven }: W) => ({
  from: from as W["from"],
  to,
  ...(fromTimeGiven && from !== null ? { fromTimeGiven: true as const } : {}),
  ...(toTimeGiven && to !== null ? { toTimeGiven: true as const } : {}),
})

/** An announced disruption after validation: catalogue ids only, windows in order. */
export type AnnouncedDisruption = {
  /** Stable for the same announcement: the kind, stations and first window. */
  id: string
  kind: AnnouncedKind
  /** For a suspension: the two ends of the stretch. */
  fromStationId?: string
  toStationId?: string
  /** For skipped stops: the closed stations. */
  stationIds: string[]
  /** Only these lines, when the announcement names some; otherwise every line through the stations. */
  lineIds: RailLineId[]
  windows: AnnouncedWindow[]
  /** What is being done or what happened; missing when Israel Railways does not say. */
  reason?: LocalizedText
  alternatives: TravelAlternative[]
  link?: string
  sourceIds: string[]
}

/** An open-ended window is not trusted past this: Israel Railways drops resolved updates, but not always promptly. */
export const OPEN_ENDED_WINDOW_MS = 24 * 60 * 60_000

const NAIVE_ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/
const naiveMs = (iso: string): number => Date.parse(`${iso}Z`)

/** Written as asked, and a time there is: not the 40th of a 13th month, which would compare as neither past nor future. */
const isNaiveIso = (iso: string): boolean =>
  NAIVE_ISO.test(iso) && !Number.isNaN(naiveMs(iso)) && new Date(naiveMs(iso)).toISOString().startsWith(iso)

const stationById = new Map(stations.map((s) => [s.id, s]))
const lineIds = new Set<string>(RAIL_LINES.map((l) => l.id))

/** A stable ten-hex-digit key for an announcement (FNV-1a, 64-bit): an identity, nothing cryptographic. */
export const shortHash = (parts: string[]): string => {
  let hash = 0xcbf29ce484222325n
  for (const char of parts.join("|")) {
    hash ^= BigInt(char.codePointAt(0) ?? 0)
    hash = (hash * 0x100000001b3n) & 0xffffffffffffffffn
  }
  return hash.toString(16).padStart(16, "0").slice(0, 10)
}

/** The windows that make sense and are not over yet by `endMs`, in order. */
export const usableWindows = <W extends UpdateWindow>(
  extracted: W[],
  nowNaiveMs: number,
  endMs: (w: W) => number = windowEndMs,
): W[] => {
  const windows: W[] = []
  for (const w of extracted) {
    if ((w.from !== null && !isNaiveIso(w.from)) || (w.to !== null && !isNaiveIso(w.to))) continue
    if (w.to !== null && naiveMs(w.to) <= windowStartMs(w)) continue
    // Over already: nothing to show.
    if (endMs(w) <= nowNaiveMs) continue
    windows.push(w)
  }
  return windows.sort((a, b) => windowStartMs(a) - windowStartMs(b))
}

export const usableLink = (link: string | null): string | undefined => (link && /^https?:\/\//.test(link) ? link : undefined)

/**
 * The model's output checked against the catalogue. Whatever does not fit is dropped
 * (and logged), never guessed: a disruption on the map has to be right.
 */
export const normalizeExtraction = (extraction: Extraction, nowNaiveMs: number): AnnouncedDisruption[] => {
  const out: AnnouncedDisruption[] = []
  for (const d of extraction.disruptions) {
    const drop = (why: string) =>
      logger.warn(logNames.announcements.dropped, { why, kind: d.kind, note: d.note, sources: d.sourceIds })

    if (d.confidence === "low") {
      drop("low confidence")
      continue
    }

    const windows = usableWindows(d.windows, nowNaiveMs)
    if (windows.length === 0) {
      drop("no usable window")
      continue
    }

    const link = usableLink(d.link)
    const base = {
      lineIds: [] as RailLineId[],
      windows,
      reason: meaningfulReason(d.reason),
      alternatives: d.alternatives,
      link,
      sourceIds: d.sourceIds,
    }

    if (d.kind === "suspension") {
      const from = d.fromStationId ?? ""
      const to = d.toStationId ?? ""
      if (!stationById.has(from) || !stationById.has(to) || from === to) {
        drop(`suspension ends unknown: ${from}–${to}`)
        continue
      }
      // Nothing in the catalogue runs that stretch: a misread, or a stretch the map does not have.
      if (!RAIL_LINES.some((line) => runsStretch(line, from, to))) {
        drop(`no line runs ${from}–${to}`)
        continue
      }
      out.push({
        id: `announcement:${shortHash(["suspension", from, to, windows[0].from])}`,
        kind: "suspension",
        fromStationId: from,
        toStationId: to,
        stationIds: [],
        ...base,
        lineIds: linesNamed(d, (line) => runsStretch(line, from, to)),
      })
      continue
    }

    const closed = [...new Set(d.stationIds)].filter((id) => stationById.has(id))
    if (closed.length === 0) {
      drop("no known closed station")
      continue
    }
    out.push({
      id: `announcement:${shortHash(["skippedStops", ...closed, windows[0].from])}`,
      kind: "skippedStops",
      stationIds: closed,
      ...base,
      lineIds: linesNamed(d, (line) => closed.some((id) => line.stationIds.includes(id))),
    })
  }
  return out
}

/**
 * The lines the model named that really run the stations, as the restriction to apply. Naming
 * none that does (or none at all) means no restriction: every line through the stations. The
 * model is asked to always name them, so an empty answer is logged as a prompt miss.
 */
const linesNamed = (d: ExtractedDisruption, runs: (line: RailLineDefinition) => boolean): RailLineId[] => {
  const named = RAIL_LINES.filter((line) => d.lineIds.includes(line.id))
  const valid = named.filter(runs).map((line) => line.id)
  if (valid.length === 0) logger.warn(logNames.announcements.linesUnnamed, { lineIds: d.lineIds, note: d.note })
  return valid
}

/** Whether the line's track has both ends of the stretch, calling there or running through. */
const runsStretch = (line: RailLineDefinition, a: string, b: string): boolean => {
  const corridor = corridorOf(line)
  return corridor.some((stop) => stop.stationId === a) && corridor.some((stop) => stop.stationId === b)
}

export const windowStartMs = (w: UpdateWindow): number => (w.from === null ? Number.NEGATIVE_INFINITY : naiveMs(w.from))
export const windowEndMs = (w: UpdateWindow): number => (w.to === null ? windowStartMs(w) + OPEN_ENDED_WINDOW_MS : naiveMs(w.to))

/** The window in force at `nowNaiveMs`, if any. */
export const activeWindow = (d: AnnouncedDisruption, nowNaiveMs: number): AnnouncedWindow | undefined =>
  d.windows.find((w) => naiveMs(w.from) <= nowNaiveMs && nowNaiveMs < windowEndMs(w))

/**
 * The part of `line` with no service when the track between `a` and `b` is closed, as the line's
 * calling stations in order — or nothing when the stretch is not on its track. An end the line
 * only runs through widens the part to the calling station before or after it: with Netanya to
 * Tel Aviv closed, a line calling at Binyamina and then Herzliya has no trains from Binyamina on.
 */
const stretchOf = (line: RailLineDefinition, a: string, b: string): DisruptionSection | undefined => {
  const corridor = corridorOf(line)
  const i = corridor.findIndex((stop) => stop.stationId === a)
  const j = corridor.findIndex((stop) => stop.stationId === b)
  if (i < 0 || j < 0) return undefined
  let lo = Math.min(i, j)
  let hi = Math.max(i, j)
  while (lo > 0 && !corridor[lo].calls) lo--
  while (hi < corridor.length - 1 && !corridor[hi].calls) hi++
  const stationIds = corridor
    .slice(lo, hi + 1)
    .filter((stop) => stop.calls)
    .map((stop) => stop.stationId)
  return { fromStationId: stationIds[0], toStationId: stationIds[stationIds.length - 1], stationIds }
}

/**
 * What an announced disruption does to `line` during one of its windows, as the status schema has
 * it — nothing when it is not on the line. A suspension of the line's whole corridor makes it
 * `suspended`, of part of it `partSuspended`; closed stations count as `minorDelays`, as skipped
 * stops do from the live feed.
 */
export const announcedOnLine = (
  line: RailLineDefinition,
  d: AnnouncedDisruption,
  window: AnnouncedWindow,
): Disruption | undefined => {
  if (d.lineIds.length > 0 && !d.lineIds.includes(line.id)) return undefined

  let section: DisruptionSection | undefined
  let level: ServiceStatusLevel
  if (d.kind === "suspension") {
    section = stretchOf(line, d.fromStationId as string, d.toStationId as string)
    if (!section) return undefined
    level = section.stationIds.length === line.stationIds.length ? "suspended" : "partSuspended"
  } else {
    const closed = line.stationIds.filter((id) => d.stationIds.includes(id))
    if (closed.length === 0) return undefined
    section = { fromStationId: closed[0], toStationId: closed[closed.length - 1], stationIds: closed }
    level = "minorDelays"
  }

  return {
    id: d.id,
    kind: d.kind,
    level,
    section,
    trains: [],
    source: "announcement",
    reason: d.reason,
    alternatives: d.alternatives,
    link: d.link,
    validity: validityOf(window),
  }
}

/** The announced disruptions in force on `line` right now. */
export const announcedDisruptionsForLine = (
  line: RailLineDefinition,
  announced: AnnouncedDisruption[],
  nowNaiveMs: number,
): Disruption[] => {
  const out: Disruption[] = []
  for (const d of announced) {
    const window = activeWindow(d, nowNaiveMs)
    const disruption = window && announcedOnLine(line, d, window)
    if (disruption) out.push(disruption)
  }
  return out
}

// --- the prompt ----------------------------------------------------------------------

export const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

/**
 * The catalogue as the model sees it: every line with its stations in order (ids with Hebrew and
 * English names, the stations it runs through without stopping marked), then every station with
 * the lines calling at it and the lines running through it — the index the model reads
 * `lineIds` off.
 */
export const catalogueText = (): string => {
  if (catalogueTextCache === undefined) catalogueTextCache = buildCatalogueText()
  return catalogueTextCache
}
let catalogueTextCache: string | undefined

const buildCatalogueText = (): string => {
  const label = (id: string): string => {
    const station = stationById.get(id)
    return station ? `${id} ${station.hebrew} (${station.english})` : id
  }
  const lines = RAIL_LINES.map((line) => {
    const stops = corridorOf(line).map((stop) => (stop.calls ? label(stop.stationId) : `(through ${label(stop.stationId)})`))
    return `line ${line.id} — ${line.name.he} / ${line.name.en}, ${line.stationIds.length} stations:\n  ${stops.join(" › ")}`
  })
  const index = stations
    .map((s) => {
      const calling = RAIL_LINES.filter((line) => line.stationIds.includes(s.id)).map((line) => line.id)
      const through = RAIL_LINES.filter((line) => corridorOf(line).some((stop) => stop.stationId === s.id && !stop.calls)).map(
        (line) => line.id,
      )
      if (calling.length === 0 && through.length === 0) return undefined
      const aliases = s.alias?.length ? ` | also: ${s.alias.join(", ")}` : ""
      const runsThrough = through.length ? `; runs through without stopping: ${through.join(", ")}` : ""
      return `${s.id} ${s.hebrew} | ${s.english}${aliases} → lines ${calling.join(", ")}${runsThrough}`
    })
    .filter((row): row is string => row !== undefined)
  return `LINES — catalogue id, name, and the stations in order (station id, Hebrew name, English name). A line's trains call at these stations and no others; the first and last are its termini. A station in parentheses marked "through" is one the line's trains pass without stopping: it is on the line's track, so a suspension there cuts this line too.
${lines.join("\n")}

STATIONS — station id, names, the catalogue lines calling there, and the lines running through without stopping. Only the ids listed here exist.
${index.join("\n")}`
}

/** For both readings: passengers are shown an hour only when Israel Railways gave it. */
export const GIVEN_TIMES_PROMPT = `- fromTimeGiven / toTimeGiven say whether the text itself states that hour, in digits: true for "החל מהשעה 22:00", "החל מהשעה 22:00 בקירוב", "עד 12:00", "עד יום ראשון בשעה 04:00". false when it gives only a day or a part of one ("ביום שישי", "מוצ"ש", "בלילה") and the hour comes from the rules here, and for the period a pop-up is shown. A departure time of a train, or the hour a match or a concert starts, is not the hour of the window. They never change what "from" and "to" are.`

export const systemPrompt = (nowNaiveMs: number): string => {
  const now = new Date(nowNaiveMs)
  const nowIso = now.toISOString().slice(0, 19)
  return `You read Israel Railways' published service updates and the pop-ups of its website (Hebrew, sometimes with an English version) and extract the disruptions to train service they describe, for a live status map of the network. You answer only with the structured output.

NOW: ${nowIso} Israel local time, a ${WEEKDAYS[now.getUTCDay()]}. All times you output are Israel local wall-clock time in the same "YYYY-MM-DDTHH:MM:SS" form, never UTC.

WHAT COUNTS AS A DISRUPTION
- kind "suspension": no trains on a stretch of line, for any reason — planned works ("תופסק תנועת הרכבות בין תחנות X ו-Y"), trains starting and ending short of their usual terminus ("הרכבות יתחילו ויסיימו את נסיעתן בתחנת X" → the stretch beyond X has no service), a whole line not running, an unplanned stop of traffic (fire, power failure, security). fromStationId/toStationId are the two ends of the stretch, as catalogue ids. When the update names the stretch by a station and a direction ("בין חיפה מרכז לכיוון הצפון"), the far end is the last station of the catalogue line in that direction.
- kind "skippedStops": stations closed to service while trains still run through them ("תחנות X, Y ו-Z תיסגרנה לשירות"). stationIds lists the closed stations. When the same update also suspends a stretch, the stations on that stretch belong to the suspension, not here; list only the closed stations outside it.
- One update can yield several disruptions (a suspended stretch plus closed stations on a branch; different scopes on different days). Several updates about the same works yield ONE disruption with every sourceId.

WHAT DOES NOT COUNT — return nothing for these
- extra trains for concerts, matches and festivals; holiday, Shabbat and daylight-saving timetables; new lines, new stations, more frequent trains; fares, refunds, vouchers, free travel, app validation; escalators, elevators, entrances, access paths and station-facility works, especially when the update says train traffic is unaffected ("אין שינוי בתנועת הרכבות"); general information pages ("מידע על מערך ההיסעים"); an update saying traffic has resumed ("חודשה תנועת הרכבות") ends a disruption rather than creating one.
- passenger caps and voucher schemes on the Jerusalem line are not disruptions.

AREAS
- Never guess a stretch from an area ("באזור בנימינה") or a line named alone ("בקו החוף"): when neither the update nor its page says which stations, return nothing for it.

PAGES
- "page" is the text of the update's page on the site. The feed's text is often only a summary of it ("יחולו שינויים זמניים"), and the page has the stations, lines and hours: read both, and where they differ the page wins. Pages also carry boilerplate (compensation, call centre numbers, apologies), which is not about this update.
- Works listed line by line give one suspension per line, or per lines cut at the same two stations. "במתכונת מפוצלת בין תחנות A ו-B, ובין תחנות C ו-D" means that line's trains run A–B and C–D, so it has no service between B and C, the two inner ends. "רכבות בקו X–Y תחלנה ותסיימנה את נסיעתן בתחנה Z" means no service beyond Z on that line.
- When a page names the lines like that, lineIds is exactly those lines, not every line on the track.
- Worked example. Stations קיסריה-פרדס חנה and בנימינה closed; "רכבות בקו מודיעין מרכז–נהריה תופעלנה במתכונת מפוצלת בין תחנות מודיעין מרכז וחדרה מערב, ובין תחנות חיפה חוף הכרמל ונהריה"; "רכבות בקו באר שבע מרכז-נהריה … בין תחנות באר שבע מרכז והרצליה, ובין תחנות חיפה חוף הכרמל ונהריה"; "רכבות בקו אשקלון בנימינה תחלנה ותסיימנה את נסיעתן בתחנה חדרה מערב" yields three suspensions with the same windows, reason and alternatives: 3100→2300 with lineIds ["1"]; 3500→2300 with lineIds ["3"]; 3100→2800 with lineIds ["2"]. The closed stations lie on those stretches, so no skippedStops entry.

POP-UPS
- An item marked "pop-up" is shown on the home page during the period given. It is usually about an incident going on now. When its text gives no times of its own, its window is exactly that period. When it does (a pop-up about next Friday's works), the window is the one in the text.

WINDOWS
- One window per continuous period. Recurring works (several weekends) are several windows on one disruption.
- Dates are day.month.year, e.g. 20.8.26 is 2026-08-20; a date without a year is the next occurrence from NOW.
- "החל מהלילה שבין רביעי לחמישי בשעה 00:01" starts Thursday 00:01. "עד יום ראשון בשעה 04:00 עם חידוש השירות" ends Sunday 04:00. "ביום שישי בלבד" runs Friday 00:00 to Saturday 04:00. "מוצ"ש" starts Saturday 16:00. "החל מהשעה 22:00 בקירוב" starts at 22:00 that day. When an end is given only as a day, use 04:00 of the following day (traffic returns to normal at 04:00). When works "return to normal on Sunday at 04:00", every window of that weekend ends then — but only then: "השירות יחזור לסדרו במוצאי שבת" ends Saturday 16:00, because Saturday-night trains run, except when the works are of the Friday alone ("ביום שישי 8.1.27 בלבד"), which end Saturday 04:00 all the same, no trains running in between; "יחזור לסדרו ביום שישי בשעה 12:00" ends Friday 12:00. The end the update gives always wins over the 04:00 default.
- A weekend listed day by day is ONE window when the days touch. "חמישי 27.8 החל מהשעה 22:00", "שישי 28.8 כולל רכבות הלילה שבין חמישי לשישי" and "מוצ"ש 29.8 כולל רכבות הלילה שבין מוצ"ש לראשון", with traffic back to normal on Sunday at 04:00, is one window 2026-08-27T22:00:00 to 2026-08-30T04:00:00 — do not split it at Shabbat, when no trains run anyway. A stand-alone "מוצ"ש 22.8" the weekend before is its own window, Saturday 16:00 to Sunday 04:00.
${GIVEN_TIMES_PROMPT}
- Give "to" whenever the update lets you infer it; null only for an unplanned stop with no end at all.
- Skip windows that ended before NOW.

STATIONS AND LINES
- Line ids ("1", "3X", "12" …) are this system's internal keys. Israel Railways publishes no line numbers, and passengers never see these ids; updates name a line by its termini ("קו מודיעין – ירושלים", "קו העמק"). Resolve such names through the LINES list below (by termini and stations), never by any number in the text.
- Use catalogue station ids only, from the STATIONS index below. Resolve nicknames and abbreviations there (ת"א = תל אביב, פ"ת = פתח תקווה, ראשל"צ = ראשון לציון, "חיפה מרכז" = חיפה מרכז השמונה, "אשדוד" = אשדוד עד הלום, "מרכזית המפרץ" = HaMifrats Central, "קו העמק" = the Valley line, line 11, Beit She'an to Atlit). Never invent an id.
- lineIds is REQUIRED and never empty: every catalogue line the disruption affects. Read it off the STATIONS index — for a suspension, the lines found at BOTH ends of the stretch, counting a line that runs through an end without stopping as found there (its trains use the same track, so they are cut too); a line found at only one end is not affected. For closed stations, the lines calling at any of them (a line running through without stopping loses nothing). Then remove a line the update says keeps running ("קו מודיעין-ירושלים יפעל כסדרו" removes line 10). Do not infer lines from names or geography; the index is the only source.
- Worked example. "הופסקה זמנית תנועת הרכבות בין נתניה לתל אביב סבידור מרכז" is 3300→3700. Netanya lists lines 1, 2, 7 calling and 3, 3X running through; Tel Aviv Savidor lists 1, 2, 3, 3X, 5, 25, 6, 7. Found at both ends: lineIds ["1", "2", "3", "3X", "7"]. Lines 5, 25 and 6 are only at Savidor and keep running.
- A stretch named by a station and a direction ("בין חיפה מרכז לכיוון הצפון") runs to the end of each line in that direction, and the lines fan out: give one suspension per branch, each with its own far end and lineIds. North of Haifa Center (2100) that is the Nahariya branch (to 1600: lines 1, 3), the Karmiel branch (to 1840: lines 3X, 4) and the Valley branch (to 1280: line 11).
- Worked example. "תופסק תנועת הרכבות בין חיפה מרכז לכיוון הצפון … הרכבות יתחילו ויסיימו את נסיעתן בתחנת חיפה מרכז השמונה. תחנות סגורות לשירות: נהריה, עכו, קריית מוצקין, קריית חיים, חוצות המפרץ, מרכזית המפרץ, כרמיאל, אחיהוד, וקו העמק" yields three suspensions, all with the same windows, reason and alternatives: 2100→1600 with lineIds ["1", "3"]; 2100→1840 with lineIds ["3X", "4"]; 2100→1280 with lineIds ["11"]. The closed stations all lie on those stretches, so no skippedStops entry is needed.

REASON AND ALTERNATIVES
${REASON_PROMPT}
- Every translation is entirely in its own script: transliterate station and place names ("Modi'in Center", "Модиин-Центр", "موديعين مركز", "كريات جات"), never leave a Hebrew word inside the English, Russian or Arabic text.
- Every alternative description is shown to passengers as a line of its own, so write it as a sentence-case phrase: a capital first letter in English and Russian ("Shuttles from Haifa to the northern stations"), no trailing full stop.
- alternatives: only what the update actually offers. Israel Railways' own replacement buses ("היסעים", "מערך היסעים") are mode "shuttle", free when "ללא עלות"; reinforced public bus lines ("יתוגברו קווי אוטובוס") are mode "bus"; a train routing to use instead ("ניתן לנסוע בקו העובר דרך קריית גת") is mode "train"; light rail is "lightRail". Say between which stations when the update does. Empty when none is offered.
- link: the update's link, if any.
- confidence "low" when you had to guess stations or dates; such disruptions are not shown.

${catalogueText()}`
}

/** The updates as the model is given them, here and in updates.ts. */
export const userPrompt = (items: AnnouncementItem[]): string => {
  const blocks = items.map((item) => {
    const lines = [
      `id: ${item.id}`,
      item.popup
        ? `pop-up, shown: ${item.popup.from ?? "from now"} to ${item.popup.to ?? "no end given"}`
        : `api date: ${item.date}`,
      `link: ${item.link ?? "none"}`,
      `tagged stations: ${item.stationIds.length ? item.stationIds.join(", ") : "none"}`,
      `he: ${item.he.header}\n${item.he.content}`,
    ]
    if (item.details) lines.push(`page: ${item.details}`)
    if (item.en) lines.push(`en: ${item.en.header}\n${item.en.content}`)
    return lines.join("\n")
  })
  return `Israel Railways' current service updates, ${items.length} in all:\n\n${blocks.join("\n\n---\n\n")}`
}

// --- the model call -------------------------------------------------------------------

export type Extractor = (items: AnnouncementItem[], nowNaiveMs: number) => Promise<Extraction>

export const claudeClient = (apiKey = config.anthropicApiKey, binding = claudeBinding()): Anthropic => {
  // The SDK insists on a key; the binding replaces it.
  const auth = !apiKey && binding ? { apiKey: "binding", fetch: binding.fetch.bind(binding) } : { apiKey }
  return new Anthropic({ ...auth, maxRetries: 2, timeout: 300_000 })
}

const EFFORTS = ["low", "medium", "high", "xhigh", "max"] as const
type Effort = (typeof EFFORTS)[number]

/** What the settings say about effort, for a request's output_config. */
export const effortConfig = (): { effort?: Effort } => {
  const effort = EFFORTS.find((e) => e === config.anthropicEffort)
  return effort ? { effort } : {}
}

/** Why a response has nothing to read, as an error. */
export const noOutputError = (response: {
  model: string
  stop_reason: string | null
  stop_details?: { explanation?: string | null } | null
}): Error =>
  new Error(
    `Claude returned no structured output (model ${response.model}, stop reason ${response.stop_reason}${
      response.stop_details?.explanation ? `: ${response.stop_details.explanation}` : ""
    })`,
  )

/** The disruptions the model reads out of the updates, before validation. */
export const extractDisruptions: Extractor = async (items, nowNaiveMs) => {
  const response = await claudeClient().beta.messages.parse({
    model: config.anthropicModel,
    max_tokens: 16000,
    // A request a safety classifier declines is re-run server-side on Anthropic's recommended fallback model.
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    system: systemPrompt(nowNaiveMs),
    messages: [{ role: "user", content: userPrompt(items) }],
    output_config: {
      ...effortConfig(),
      format: betaZodOutputFormat(ExtractionSchema),
    },
  })
  const parsed = response.parsed_output
  if (response.stop_reason === "refusal" || !parsed) throw noOutputError(response)
  return parsed
}
