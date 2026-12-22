/**
 * upcoming.ts — the evening-before notice about planned works. Pure: feed it
 * what Israel Railways announced (service-status/extraction.ts) and the clock.
 *
 * The live alerts (derive.ts) speak of what is wrong at a station right now, so
 * works announced days ahead used to reach a rider only once they had begun. In
 * the evening, a station whose works reach the rider tomorrow is told about them.
 *
 * It is the day of the works that has to be one the rider asked for, not the day
 * the notice goes out: someone travelling Sunday to Thursday hears on Saturday
 * evening about Sunday, and on Thursday evening nothing about Friday. Works that
 * last for days are told once, before the first day that counts for that rider.
 */
import catalogue from "../../../../packages/catalogue/lines.json"
import {
  type AnnouncedDisruption,
  type AnnouncedWindow,
  announcedOnLine,
  windowEndMs,
  windowStartMs,
} from "../service-status/extraction"
import { RAIL_LINES } from "../status/lines"
import { type Disruption, type ServiceStatusLevel, compareLevels } from "../types/service-status"
import { DAY_TYPES, type DayType } from "../types/station-alerts"
import { NIGHT_UNTIL_MINUTES, currentDayType } from "./day-type"
import type { AlertHeadline, AlertMemory, StationAlertState } from "./derive"

const MINUTE_MS = 60_000
const DAY_MS = 24 * 60 * MINUTE_MS
/** Every change of the timetable's day falls on a half hour. */
const STEP_MS = 30 * MINUTE_MS
/** By then a window has met every kind of day. */
const SCAN_MS = 8 * DAY_MS

/** When the notices go out, in minutes past midnight: once Shabbat is over all year round, and before it gets late. */
const EVENING_FROM_MINUTES = 20 * 60 + 30
const EVENING_UNTIL_MINUTES = 22 * 60 + 30

const startOfDay = (naiveMs: number): number => Math.floor(naiveMs / DAY_MS) * DAY_MS
const minutesOfDay = (naiveMs: number): number => (naiveMs - startOfDay(naiveMs)) / MINUTE_MS

/** The evening it is ("YYYY-MM-DD"), or undefined outside the hours the notices go out in. */
export const noticeEvening = (nowNaiveMs: number): string | undefined => {
  const minutes = minutesOfDay(nowNaiveMs)
  if (minutes < EVENING_FROM_MINUTES || minutes >= EVENING_UNTIL_MINUTES) return undefined
  return new Date(nowNaiveMs).toISOString().slice(0, 10)
}

/**
 * The kind of day a moment counts as for a notice. The small hours count only as the night trains
 * of Monday to Thursday: works "until Sunday at 04:00" are not Sunday's, and works "from Friday at
 * 00:01" are not news to someone who travels Sunday to Thursday.
 */
const noticeDayType = (naiveMs: number): DayType | undefined => {
  const dayType = currentDayType(naiveMs)
  if (minutesOfDay(naiveMs) >= NIGHT_UNTIL_MINUTES) return dayType
  return dayType === "night" && new Date(naiveMs).getUTCDay() !== 5 ? dayType : undefined
}

/** When the window first touches each kind of day. */
const firstMoments = (window: AnnouncedWindow): Partial<Record<DayType, number>> => {
  const from = windowStartMs(window)
  const until = Math.min(windowEndMs(window), from + SCAN_MS)
  const first: Partial<Record<DayType, number>> = {}
  for (let at = from; at < until; at = (Math.floor(at / STEP_MS) + 1) * STEP_MS) {
    const dayType = noticeDayType(at)
    if (dayType) first[dayType] ??= at
  }
  return first
}

/** The catalogue lines whose trains call at the station on that kind of day. */
const linesCalling = (stationId: string, dayType: DayType) => {
  const pattern = catalogue.patterns[dayType]
  return RAIL_LINES.filter(
    (line) =>
      pattern.lines.includes(line.id) &&
      line.stationIds.includes(stationId) &&
      !pattern.skipped.some((s) => s.lineId === line.id && s.stationId === stationId),
  )
}

/** One period of announced works that begins to matter, to someone, tomorrow. */
export type UpcomingWorks = {
  disruption: AnnouncedDisruption
  window: AnnouncedWindow
  first: Partial<Record<DayType, number>>
}

/** Tomorrow only: works that begin later tonight were told of last evening. */
const isTomorrow = (at: number | undefined, nowNaiveMs: number): boolean =>
  at !== undefined && startOfDay(at) === startOfDay(nowNaiveMs) + DAY_MS

/** The announced works worth looking at this evening, for `upcomingNotice` to match with each station. */
export const upcomingWorks = (announced: AnnouncedDisruption[], nowNaiveMs: number): UpcomingWorks[] =>
  announced
    .flatMap((disruption) => disruption.windows.map((window) => ({ disruption, window, first: firstMoments(window) })))
    .filter(({ first }) => DAY_TYPES.some((dayType) => isTomorrow(first[dayType], nowNaiveMs)))

export type UpcomingNotice = {
  /** The worst of the works, which the notice is about. */
  headline: AlertHeadline
  level: ServiceStatusLevel
  /** When they first reach a day the rider asked for (naive). */
  at: number
  window: AnnouncedWindow
  /** Every announcement that reaches the station then, so none is pushed again as it begins. */
  ids: string[]
}

/** What to tell a station's follower this evening about the works ahead, if anything. */
export const upcomingNotice = (
  works: UpcomingWorks[],
  choice: { stationId: string; lineIds: string[] | null; dayTypes?: DayType[] | null },
  nowNaiveMs: number,
): UpcomingNotice | undefined => {
  let notice: UpcomingNotice | undefined
  const ids = new Set<string>()
  for (const { disruption, window, first } of works) {
    // The lines it touches here, each from the first moment its trains call on a day asked for.
    const onLines = new Map<string, { disruption: Disruption; at: number }>()
    for (const dayType of choice.dayTypes ?? DAY_TYPES) {
      const at = first[dayType]
      if (at === undefined) continue
      for (const line of linesCalling(choice.stationId, dayType)) {
        if (choice.lineIds && !choice.lineIds.includes(line.id)) continue
        const onLine = announcedOnLine(line, disruption, window)
        if (!onLine?.section?.stationIds.includes(choice.stationId)) continue
        onLines.set(line.id, { disruption: onLine, at: Math.min(at, onLines.get(line.id)?.at ?? at) })
      }
    }
    // One start for the station: a line that joins in later (one that runs only at the weekend) is not a new story.
    const at = Math.min(...[...onLines.values()].map((onLine) => onLine.at))
    if (!isTomorrow(at, nowNaiveMs)) continue
    ids.add(disruption.id)
    for (const [lineId, onLine] of onLines) {
      if (onLine.at !== at) continue
      const { id, kind, source, level, section, reason } = onLine.disruption
      const order = notice ? compareLevels(level, notice.level) || notice.at - at : 1
      if (order <= 0 || !section) continue
      const { fromStationId, toStationId } = section
      notice = {
        headline: { id, lineId, kind, source, section: { fromStationId, toStationId }, reason },
        level,
        at,
        window,
        ids: [],
      }
    }
  }
  return notice && { ...notice, ids: [...ids] }
}

/** What to remember of a notice that went out, beside the works told of before that are still to begin. */
export const rememberNotice = (
  before: AlertMemory | undefined,
  notice: UpcomingNotice,
  evening: string,
  nowNaiveMs: number,
): NonNullable<AlertMemory["upcoming"]> => {
  const { ids, level } = notice
  const until = startOfDay(nowNaiveMs) + 2 * DAY_MS
  const standing = (before?.upcoming?.works ?? []).filter((w) => nowNaiveMs < w.until && !ids.includes(w.id))
  return { evening, works: [...standing, ...ids.map((id) => ({ id, level, until }))] }
}

/** Whether the state is the works the device was told of the evening before, no worse than it was told. */
export const wasForetold = (memory: AlertMemory | undefined, state: StationAlertState, nowNaiveMs: number): boolean => {
  if (state.kind !== "planned") return false
  const told = memory?.upcoming?.works.find((w) => w.id === state.headline?.id)
  return told !== undefined && nowNaiveMs < told.until && compareLevels(state.level, told.level) <= 0
}
