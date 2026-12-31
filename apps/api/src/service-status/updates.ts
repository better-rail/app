/**
 * updates.ts — every change Israel Railways announced, one by one, for the
 * Updates tab of the status screens.
 *
 * The map shows what is disrupted right now, and only what it can place on a
 * line (extraction.ts). Passengers also want to know what is coming, and what
 * has no stretch to colour: next Friday's works, a station's new entrance, more
 * trains on a line. So the same feed is read a second time, into short texts in
 * the app's four languages, each with its dates, lines and stations.
 *
 * A call of its own, so that neither reading takes the other down.
 *
 * As in extraction.ts, `extractUpdates` calls Claude; `normalizeUpdates` and
 * `updatesAt` are pure.
 */
import { betaZodOutputFormat } from "@anthropic-ai/sdk/helpers/beta/zod"
import { z } from "zod/v4"

import { config } from "../config"
import { logNames, logger } from "../logs"
import { RAIL_LINES, type RailLineDefinition, type RailLineId } from "../status/lines"
import {
  type LocalizedText,
  SERVICE_UPDATE_CATEGORIES,
  type ServiceUpdate,
  type ServiceUpdateCategory,
} from "../types/service-status"
import { type AddedStops, addedStopTexts, isSameWindow } from "./added-stops"
import {
  type AnnouncedDisruption,
  type AnnouncementItem,
  GIVEN_TIMES_PROMPT,
  LocalizedTextSchema,
  type UpdateWindow,
  WEEKDAYS,
  WindowSchema,
  activeWindow,
  announcedOnLine,
  catalogueText,
  claudeClient,
  effortConfig,
  noOutputError,
  shortHash,
  usableLink,
  usableWindows,
  userPrompt,
  validityOf,
  windowEndMs,
  windowStartMs,
} from "./extraction"
import { REASON_PROMPT, meaningfulReason } from "./reasons"

// --- what the model returns ------------------------------------------------------------

const ExtractedUpdateSchema = z.object({
  sourceIds: z.array(z.string()).describe("ids of every item this update comes from"),
  category: z
    .enum(SERVICE_UPDATE_CATEGORIES)
    .describe(
      "disruption = service is worse than usual (works, closures, delays, a fault); service = trains added or the timetable changed; station = something at a station (an entrance, an access path, a lift)",
    ),
  isFault: z
    .boolean()
    .describe(
      "true when something broke or happened, now or a while ago: a fault, a fire, an accident, a security incident, a lift or an escalator out of order. false for anything planned, and for a path or an entrance closed for works.",
    ),
  title: LocalizedTextSchema.describe("What it is about, in a few words, without dates. Same meaning in every language."),
  reason: LocalizedTextSchema.nullable().describe(
    "Why, as a label of a few words in all four languages; null when no cause is given.",
  ),
  summary: LocalizedTextSchema.describe(
    "What changes, where and for whom, in one to three sentences that are clear without the original.",
  ),
  details: z
    .array(LocalizedTextSchema)
    .describe("Every specific the page gives beyond the summary, one point each, in its order. Empty when there are none."),
  lineIds: z.array(z.string()).describe("Catalogue ids of the lines whose trains change. Empty when none do."),
  closedStationIds: z
    .array(z.string())
    .describe("Catalogue ids of the stations closed to passengers. Empty when none are, or only a part of one is."),
  stationIds: z
    .array(z.string())
    .describe("Catalogue ids of the stations it is about or whose trains it changes by name. Empty when it names none."),
  addedStopStationIds: z
    .array(z.string())
    .describe(
      "Catalogue ids of the stations where trains that otherwise pass, or some of them, will also stop. Empty unless the item says so.",
    ),
  windows: z
    .array(
      WindowSchema.extend({
        from: WindowSchema.shape.from
          .nullable()
          .describe(
            "When it starts or started, in the same form. null when it is in force and the item does not say since when.",
          ),
      }),
    )
    .describe("Every period it is in force."),
  link: z.string().nullable().describe("The item's link, when it has one."),
  confidence: z.enum(["high", "medium", "low"]),
  note: z.string().describe("One line in English on how it was read, for the logs."),
})

export const UpdatesExtractionSchema = z.object({ updates: z.array(ExtractedUpdateSchema) })

export type ExtractedUpdate = z.infer<typeof ExtractedUpdateSchema>
export type UpdatesExtraction = z.infer<typeof UpdatesExtractionSchema>

// --- what is kept ------------------------------------------------------------------------

/** An announced change after validation: catalogue ids only, windows in order. */
export type AnnouncedUpdate = {
  /** Stable for the same announcement: its sources, category and first window. */
  id: string
  category: ServiceUpdateCategory
  /** Something broke or happened, as against what was planned. */
  isFault: boolean
  title: LocalizedText
  /** What is being done or what happened; missing when Israel Railways does not say. */
  reason?: LocalizedText
  summary: LocalizedText
  details: LocalizedText[]
  lineIds: RailLineId[]
  closedStationIds: string[]
  /** The stations it names, closed or not. Missing from the readings before there was one. */
  stationIds?: string[]
  /** Where some trains get an extra stop; which trains, once the timetable told (added-stops.ts). */
  addedStopStationIds?: string[]
  addedStops?: AddedStops
  windows: UpdateWindow[]
  link?: string
  sourceIds: string[]
  /** Those of its sources that say more, which could not be told: they stay on their station's page beside it. */
  untoldIds?: string[]
  /** The stations Israel Railways tagged its items with, for the alerts. Missing from what was read before 2027. */
  taggedStationIds?: string[]
}

/**
 * An update with no end stays for as long as Israel Railways keeps it up: once it takes it down the feed is read again
 * without it. The map trusts one for a day only (`windowEndMs`), a line shown as cut having to be right.
 */
const listedUntilMs = (w: UpdateWindow): number => (w.to === null ? Number.POSITIVE_INFINITY : windowEndMs(w))

/**
 * With no dates at all, an entrance or a path that is closed is how the station is by now, and no news to anyone. A
 * fault is, a lift out of order too.
 */
const isUndated = (w: UpdateWindow): boolean => w.from === null && w.to === null

/** Those of the stations that some line calls at, each once. */
const calledAt = (stationIds: string[]): string[] =>
  [...new Set(stationIds)].filter((id) => RAIL_LINES.some((line) => line.stationIds.includes(id)))

const hasText = (text: LocalizedText): boolean => [text.he, text.en, text.ru, text.ar].every((t) => t.trim())

/** The model's updates checked: read with confidence, written in every language, not over, naming only what exists. */
export const normalizeUpdates = (extraction: UpdatesExtraction, nowNaiveMs: number): AnnouncedUpdate[] => {
  const out: AnnouncedUpdate[] = []
  const untold = new Set<string>()
  for (const u of extraction.updates) {
    const windows = usableWindows(u.windows, nowNaiveMs, listedUntilMs)
    const why =
      u.confidence === "low"
        ? "low confidence"
        : windows.length === 0
          ? "no usable window"
          : !hasText(u.title) || !hasText(u.summary)
            ? "no text"
            : u.category === "station" && windows.every(isUndated) && !u.isFault
              ? "a station as it has long been"
              : undefined
    if (why) {
      logger.warn(logNames.announcements.updateDropped, { why, note: u.note, sources: u.sourceIds })
      if (why === "low confidence" || why === "no text") for (const id of u.sourceIds) untold.add(id)
      continue
    }
    const key = shortHash([u.category, ...[...u.sourceIds].sort(), windows[0].from ?? ""])
    out.push({
      id: `update:${key}`,
      category: u.category,
      isFault: u.isFault,
      title: u.title,
      reason: meaningfulReason(u.reason),
      summary: u.summary,
      details: u.details.filter(hasText),
      lineIds: RAIL_LINES.filter((line) => u.lineIds.includes(line.id)).map((line) => line.id),
      closedStationIds: calledAt(u.closedStationIds),
      stationIds: calledAt([...u.stationIds, ...u.addedStopStationIds]),
      addedStopStationIds: calledAt(u.addedStopStationIds),
      windows,
      link: usableLink(u.link),
      sourceIds: u.sourceIds,
    })
  }
  return withOwnIds(
    out.map((u) => {
      const untoldIds = u.sourceIds.filter((id) => untold.has(id))
      return untoldIds.length > 0 ? { ...u, untoldIds } : u
    }),
  )
}

/**
 * The apps key their lists by id, and keep the open one open by it: two updates out of one announcement must not share
 * it, nor swap theirs when the next reading has them in another order.
 */
const withOwnIds = (updates: AnnouncedUpdate[]): AnnouncedUpdate[] => {
  const scope = (u: AnnouncedUpdate) => JSON.stringify([u.lineIds, [...u.closedStationIds].sort(), u.windows, u.title.he])
  return updates.map((u) => {
    const rank = updates.filter((other) => other.id === u.id && scope(other) < scope(u)).length
    const twins = updates.slice(0, updates.indexOf(u)).filter((other) => other.id === u.id && scope(other) === scope(u)).length
    const n = rank + twins + 1
    return n === 1 ? u : { ...u, id: `${u.id}-${n}` }
  })
}

const shareItem = (a: { sourceIds: string[] }, b: { sourceIds: string[] }) => a.sourceIds.some((id) => b.sourceIds.includes(id))

/** The disruption is on a line the update names, or has a station it closes. */
const names = (u: AnnouncedUpdate, d: AnnouncedDisruption): boolean =>
  RAIL_LINES.some((line) => {
    const section = announcedOnLine(line, d, d.windows[0])?.section
    return section && (u.lineIds.includes(line.id) || section.stationIds.some((id) => u.closedStationIds.includes(id)))
  })

/**
 * The announced disruptions an update is about. One item can hold several changes, so sharing it is not enough: it has
 * to be on what the update names, and for an update that names no line, not what another one out of the item names.
 * Works at a station and those on the line may come out of one item too: only what worsens service cuts a line.
 */
const disruptionsOf = (u: AnnouncedUpdate, updates: AnnouncedUpdate[], announced: AnnouncedDisruption[]): AnnouncedDisruption[] =>
  u.category !== "disruption"
    ? []
    : announced.filter(
        (d) =>
          shareItem(u, d) &&
          (u.lineIds.length > 0
            ? names(u, d)
            : !updates.some((other) => other !== u && other.category === "disruption" && shareItem(other, d) && names(other, d))),
      )

/**
 * What of an update the map can show while `window` lasts: the stretches of its lines with no trains, and the closed
 * stations. The stretches are those of the announced disruptions it is about, so that the map shows an update as it will
 * show the day itself. An update that names no line has the ones that turn out to be cut.
 */
const mapOf = (
  u: AnnouncedUpdate,
  window: UpdateWindow,
  disruptions: AnnouncedDisruption[],
): Pick<ServiceUpdate, "lineIds" | "closures" | "closedStationIds"> => {
  const closed = new Set(u.closedStationIds)
  const closures: ServiceUpdate["closures"] = []
  const lines: RailLineDefinition[] = RAIL_LINES.filter((line) => u.lineIds.length === 0 || u.lineIds.includes(line.id))
  for (const d of disruptions) {
    const during = d.windows.find((w) => windowStartMs(w) < listedUntilMs(window) && windowEndMs(w) > windowStartMs(window))
    if (!during) continue
    for (const line of lines) {
      const section = announcedOnLine(line, d, during)?.section
      if (!section) continue
      if (d.kind === "suspension") closures.push({ lineId: line.id, section })
      else for (const id of section.stationIds) closed.add(id)
    }
  }
  const cut = (line: RailLineDefinition) =>
    closures.some((c) => c.lineId === line.id) || line.stationIds.some((id) => closed.has(id))
  return {
    lineIds: u.lineIds.length > 0 ? u.lineIds : lines.filter(cut).map((line) => line.id),
    closures,
    closedStationIds: [...closed],
  }
}

/**
 * The updates as they stand at `nowNaiveMs`, each with the window it is in or else its next one: what is in force
 * first, the latest to start on top, then what is coming, by date. Of those that do not say since when, a fault goes
 * first of all and the rest last. One in force that worsens service and that no announced disruption shows on the lines
 * right now is `prominent`: the lines alone would pass over it.
 *
 * `isOneFeed`: both were read out of the same feed. If not, an announcement may have become about other works in
 * between, and the update goes without the stretches. `onLines` are the announced disruptions some line shows now,
 * which a line without trains around does not: planned works are left at that, a fault is not.
 */
export const updatesAt = (
  updates: AnnouncedUpdate[],
  announced: AnnouncedDisruption[],
  nowNaiveMs: number,
  isOneFeed = true,
  onLines?: ReadonlySet<string>,
): ServiceUpdate[] => {
  const current: { update: ServiceUpdate; start: number }[] = []
  const upcoming: typeof current = []
  for (const u of updates) {
    // In order, so the first not over is the one in force or else the next
    const window = u.windows.find((w) => listedUntilMs(w) > nowNaiveMs)
    if (!window) continue
    const inForce = windowStartMs(window) <= nowNaiveMs
    const list = inForce ? current : upcoming
    const disruptions = disruptionsOf(u, updates, announced)
    const isOnLines = disruptions.some(
      (d) => activeWindow(d, nowNaiveMs) && (!u.isFault || (isOneFeed && (!onLines || onLines.has(d.id)))),
    )
    const map = mapOf(u, window, isOneFeed ? disruptions : [])
    const update: ServiceUpdate = {
      id: u.id,
      category: u.category,
      status: inForce ? "current" : "upcoming",
      prominent:
        inForce &&
        u.category === "disruption" &&
        // A fault with no dates to go by, for as long as Israel Railways has it up
        (isUndated(window) ? u.isFault : windowEndMs(window) > nowNaiveMs) &&
        !isOnLines,
      title: u.title,
      reason: u.reason ?? (isOneFeed ? disruptions.find((d) => d.reason)?.reason : undefined),
      summary: u.summary,
      details: [
        ...addedStopTexts((u.addedStops?.trains ?? []).filter((train) => isSameWindow(train.window, window))),
        ...u.details,
      ],
      ...map,
      stationIds: [
        ...new Set([...(u.stationIds ?? []), ...map.closedStationIds, ...map.closures.flatMap((c) => c.section.stationIds)]),
      ],
      // An announcement can have been edited since; what the new one says is then on the station's page only
      noticeIds: isOneFeed ? u.sourceIds.filter((id) => !u.untoldIds?.includes(id)) : [],
      validity: validityOf(window),
      link: u.link,
    }
    // With nothing said of since when, a fault is of now, and anything else of long ago
    list.push({ update, start: window.from === null && u.isFault ? Number.POSITIVE_INFINITY : windowStartMs(window) })
  }
  current.sort((a, b) => b.start - a.start)
  upcoming.sort((a, b) => a.start - b.start)
  return [...current, ...upcoming].map(({ update }) => update)
}

// --- the prompt ----------------------------------------------------------------------

export const updatesPrompt = (nowNaiveMs: number): string => {
  const now = new Date(nowNaiveMs)
  return `You read what Israel Railways publishes for passengers (its service updates with their pages, and the pop-ups of its website; Hebrew, sometimes with an English version) and write the Updates tab of a trains app: every change to train service or at a station it announced, each as a short item in Hebrew, English, Russian and Arabic. You answer only with the structured output.

NOW: ${now.toISOString().slice(0, 19)} Israel local time, a ${WEEKDAYS[now.getUTCDay()]}. All times you output are Israel local wall-clock time in the same "YYYY-MM-DDTHH:MM:SS" form, never UTC.

THE ITEMS
- "he" is the item in the feed. "page" is the text of its page on the site, which has the specifics: read both, and where they differ the page wins. Pages also carry boilerplate (compensation, call centre numbers, apologies, advice to check the route planner), which is not part of the update.
- An item marked "pop-up" is shown on the home page during the period given, usually about an incident going on now. When its text gives no times of its own, its window is exactly that period.
- Hebrew is the original. When the English says something else, the Hebrew is right.

WHAT TO LIST
- Every change with a time to it, in force or still to come: planned works, closed stations or stretches, split lines, delays and faults, trains added for an event, more frequent trains, a changed timetable, a new or closed entrance, access path or lift.
- Leave out what is not a change: standing information pages (how shuttles work, holiday traffic in general), refunds, compensation, vouchers, fares, free travel, app validation and other apps, how notifications are sent. Leave out what is over.
- Several items about the same change are ONE update with every sourceId. One item about unrelated changes is several updates.

TEXTS
- title: a label of a few words, sentence case, no dates, no trailing full stop, naming the line, area or station: "שינויים בקו החוף" / "Changes on the coastal line"; "כניסה חדשה לתחנת ירושלים יצחק נבון" / "New entrance at Jerusalem Yitzhak Navon".
- The reader sees your texts instead of the original, so every fact in it that a passenger could use has to be in them: which lines, stations, entrances and streets, from where to where, how many, how often, at what hours, what is free. Be plain and to the point, but never trade a fact for brevity: "some facilities will open gradually" is worth nothing when the page says it is the lifts.
- summary: one to three plain sentences that stand on their own: what is closed, cut, added or opened, where exactly, and for whom or on which days. Do not repeat the reason. When the lines are cut at different places, name a stretch only when no train of any of them runs on any part of it; otherwise name the lines that are cut. Leave what each line does to the details, and never give one line's stretch as if it were all of them.
- details: every specific the summary leaves out, one point each, each a full sentence of its own: what every named line does ("Trains on the Modi'in Center–Nahariya line will run only between Modi'in Center and Hadera West, and between Haifa Hof HaKarmel and Nahariya"), which stations are closed, replacement shuttles and whether they are free, hours, until when; for an entrance, where it stands and what it faces, its lifts and escalators and how many, what it connects to, and what in it does not work yet. As many points as the page has facts, usually three to eight, and none when the item has no more than the summary says. Do not say anything twice, and leave out the reason, budgets, passenger numbers, other projects, thanks, apologies and phrases that promise safety or better service.
- VOICE: write as a person at the station would tell a passenger, in whole sentences with a plain verb: what the trains do, what is open, what is closed. Name the actual places instead of summing them up in an abstract word: "split", "shortened", "on some lines and stations" leave the passenger asking which and where. No "label: value" points, no strings of nouns, none of the officialese of the original ("תופעלנה במתכונת מפוצלת", "תשוב לסדרה"). Works still to come are in the future tense. In Hebrew:
  - Trains of a line are "רכבות בקו אשקלון–בנימינה", never "רכבות אשקלון–בנימינה".
  - Not "תחנות קיסריה-פרדס חנה ובנימינה סגורות, והרכבות בקו החוף מפוצלות או מקוצרות. יופעלו היסעים ללא עלות." but "תחנות קיסריה-פרדס חנה ובנימינה ייסגרו, ורכבות קו החוף לא ייסעו בין חדרה מערב לחיפה חוף הכרמל. יהיו הסעות ללא עלות."
  - Not "התדירות עולה בחלק מהקווים והתחנות, והקו ראש העין צפון–חדרה מזרח מוארך עד חיפה חוף הכרמל." but "התדירות עולה בשעות השיא בתחנות באר שבע, בקו מודיעין–ירושלים ובתחנות נוספות. רכבות בקו ראש העין צפון–חדרה מזרח ממשיכות עד חיפה חוף הכרמל."
  - Not "רכבות אשקלון–בנימינה מתחילות ומסיימות בחדרה מערב." but "רכבות בקו אשקלון–בנימינה יתחילו ויסיימו את הנסיעה בחדרה מערב."
  - Not "השירות חוזר לסדרו במוצאי שבת, 9.1.27." but "הרכבות יחזרו לפעול כרגיל במוצאי שבת, 9.1.27."
  The English, Russian and Arabic are as natural in their own language, not word for word from the Hebrew.
- Dates are shown beside the title, so mention one only when a point holds on some of the days, or to say when service returns to normal.
- Say only what the item says. When it does not say what changes, or which trains, say just as much as it does; never fill in a guess. An extra train for a match has a direction, a station or an hour only when the item gives one.
- The same meaning in every language, each entirely in its own script: transliterate station and place names ("Modi'in Center", "Модиин-Центр", "موديعين مركز"), using the catalogue's English names but with no hyphen between a city and its station ("Tel Aviv HaShalom", "Haifa Hof HaKarmel", not "Tel Aviv - HaShalom"), and never leave a Hebrew word inside the English, Russian or Arabic.
- Lines have no numbers for passengers: name one by its termini, never by the catalogue's line id.

REASON
${REASON_PROMPT}
- null also when the title already says it: trains added for a concert, a new entrance.

LINES
- lineIds: the catalogue lines whose trains change. Match a line the item names by its termini to LINES below. For a closed stretch or station with no line named, take the lines from the STATIONS index. For an area ("קו החוף") with no stations, leave it empty rather than guess. Empty for a station update that changes no trains.
- closedStationIds: the stations closed to passengers, by the STATIONS index, including those on a stretch with no trains ("תחנות קיסריה-פרדס חנה ובנימינה תיסגרנה לשירות"). Only what the item says is closed: not the stations a line merely stops short of, and not a station with an entrance or a lift closed.
- stationIds: the stations whose passengers should see it on the station's own page: the one with the new entrance, those that get more trains, those where trains now start or end, those closed. "תחנות באר שבע" are all the stations of that city. Only stations the item names; an item's "tagged stations" are a hint, sometimes a wrong one.
- addedStopStationIds: where some trains get an extra stop ("תתווסף עצירה בתחנת ת"א השלום למספר רכבות"). Not a station that gets more trains of its own. Which trains they are is looked up in the timetable and added for you: do not write that it is not known.

WINDOWS
- One window per continuous period; recurring works (several weekends) are several windows on one update.
- Certain weekdays of a longer period are ONE window, from its first day to its last, and the weekdays go in details: "בימי ראשון - חמישי בלבד, בין התאריכים: 31.12.2026 - 29.11.2026" is 2026-11-29T00:00:00 to 2027-01-01T04:00:00, also when NOW is in the middle of it.
- Dates are day.month.year: 8.1.27 is 2027-01-08. A date without a year is the next one from NOW, or the last when the text speaks of the past.
- A day runs to 04:00 of the next one, because night trains belong to the evening before: "ביום שישי 8.1.27 בלבד" is Friday 00:00 to Saturday 04:00. An end the item gives always wins: "תשוב לסדרה במוצאי שבת" ends Saturday 16:00. Works of a Friday alone ("בלבד") still end Saturday 04:00 when service is said to return on Saturday night: no trains run in between.
- "מוצ"ש" starts Saturday 16:00: "החל ממוצ"ש, 26.12.26" is from 2026-12-26T16:00:00, and trains added "במוצ"ש" run from then to Sunday 04:00.
${GIVEN_TIMES_PROMPT}
- "from" of something that has already started is the day it started. When the item does not say since when ("שביל הגישה סגור בשל עבודות הרכבת הקלה"), "from" is null: never today's date in its place, it may have been so for months. That alone does not make the confidence low. A permanent change (a new entrance, more trains) has "to": null.
- The "api date" is often a template's and means nothing on its own.

confidence "low" when you cannot tell what changes or when; such updates are not shown. A fault or an incident with no dates is going on now ("from" and "to" null), and is not "low" for that.

${catalogueText()}`
}

// --- the model call -------------------------------------------------------------------

export type UpdatesExtractor = (items: AnnouncementItem[], nowNaiveMs: number) => Promise<UpdatesExtraction>

/** Every update in four languages is long enough to stream: a plain request that takes minutes would time out. */
export const extractUpdates: UpdatesExtractor = async (items, nowNaiveMs) => {
  const response = await claudeClient()
    .beta.messages.stream({
      model: config.anthropicModel,
      max_tokens: 64000,
      betas: ["server-side-fallback-2026-07-01"],
      fallbacks: "default",
      system: updatesPrompt(nowNaiveMs),
      messages: [{ role: "user", content: userPrompt(items) }],
      output_config: { ...effortConfig(), format: betaZodOutputFormat(UpdatesExtractionSchema) },
    })
    .finalMessage()
  const parsed = response.parsed_output
  if (response.stop_reason === "refusal" || !parsed) throw noOutputError(response)
  return parsed
}
