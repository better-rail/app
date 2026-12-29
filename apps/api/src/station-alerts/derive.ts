/**
 * derive.ts — what a subscribed station is going through, and whether that is
 * worth a push. Pure: feed it the status snapshot and the station's departures
 * (see test/unit/station-alerts.test.ts).
 *
 * Two kinds of thing are worth telling, and each is followed on its own:
 *
 * - The line is closed here: works Israel Railways announced, or a stretch no
 *   train runs, naming the station on the lines the device asked about. It is told
 *   once, again if it gets worse, and once more when it is over.
 * - One of the station's own next trains is cancelled or badly late. A rider takes
 *   a train, not a status, so the train is told of by its time and destination,
 *   and only again if it gets worse or runs after all. Nothing follows when it is
 *   over: "good service" says nothing to who was told of the 16:48. Only when several
 *   are badly late at once are they told of as severe delays, whose end is told too.
 *
 * Anything has to hold for a check cycle first, so a feed blip never pages anyone,
 * and the same station is not pushed again within a few minutes unless a train is
 * cancelled or the closure got worse.
 */
import type { Disruption, LineStatus, LocalizedText, ServiceStatusLevel, ServiceStatusSnapshot } from "../types/service-status"
import { MINOR_DELAY_MINUTES, SEVERE_DELAY_MINUTES, compareLevels, isDisruptedLevel } from "../types/service-status"
import type { StationDeparture, StationDepartures } from "../types/station-departures"

// --- the station's state --------------------------------------------------------------

/** How far ahead the station's own trains count. */
const NEXT_TRAINS_HORIZON_MS = 60 * 60_000

export type StationAlertKind = "good" | "trains" | "closure" | "planned" | "noService" | "unknown"

/** The closure the alert is about. */
export type AlertHeadline = {
  id: string
  lineId: string
  kind: Disruption["kind"]
  source: Disruption["source"]
  section: { fromStationId: string; toStationId: string } | null
  reason?: LocalizedText
}

/** One of the station's next trains. */
export type AlertTrain = Pick<
  StationDeparture,
  "trainNumber" | "time" | "destinationStationId" | "delayMinutes" | "cancelled" | "partlyCancelled" | "confirmed"
> & {
  lineId: string
  /** Until it is here, its delay included. */
  minutesAway: number
}

export type StationAlertState = {
  kind: StationAlertKind
  level: ServiceStatusLevel
  /** The worst closure naming the station, when there is one. */
  headline?: AlertHeadline
  /** The lines closed here: their cancelled trains are no news beside the headline. */
  closedLineIds: string[]
  /** The station's next trains, soonest first; null when they cannot be known right now. */
  trains: AlertTrain[] | null
  /** Stable while the situation is the same; a change means there is something new to say. */
  signature: string
}

/**
 * Whether a disruption closes a stretch. The rest (cancellations, skipped stops, delays seen in the live feed and the
 * timetable) are about single trains, which can be anywhere along the line: the station's own trains tell of them.
 */
const isClosure = (d: Pick<Disruption, "kind" | "source">): boolean =>
  d.source === "announcement" || d.kind === "suspension" || d.kind === "curtailment"

export type StationAlertInput = {
  snapshot: ServiceStatusSnapshot
  /** The station's next trains: null when they cannot be had right now. */
  departures: StationDepartures | null
  stationId: string
  /** The lines the device asked about; null for every line calling at the station. */
  lineIds: string[] | null
  /** Naive Israel wall-clock epoch ms, as the departures' times read. */
  nowNaiveMs: number
}

/** The lines of the snapshot that run through the station, limited to the ones asked about. */
export const linesThrough = (snapshot: ServiceStatusSnapshot, stationId: string, lineIds: string[] | null): LineStatus[] =>
  snapshot.lines.filter((l) => l.line.stationIds.includes(stationId) && (lineIds === null || lineIds.includes(l.lineId)))

export const deriveStationAlertState = (input: StationAlertInput): StationAlertState => {
  const { snapshot, departures, stationId, lineIds, nowNaiveMs } = input
  const lines = linesThrough(snapshot, stationId, lineIds)

  // The closures naming the station, worst first.
  const closures: (AlertHeadline & { level: ServiceStatusLevel })[] = []
  for (const line of lines) {
    for (const d of line.disruptions) {
      // A partly cancelled train is one train: the station's own trains tell whether it is missing here
      if (!isClosure(d) || d.partlyCancelled || !isDisruptedLevel(d.level)) continue
      if (!d.section?.stationIds.includes(stationId)) continue
      closures.push({
        id: d.id,
        lineId: line.lineId,
        kind: d.kind,
        source: d.source,
        level: d.level,
        section: { fromStationId: d.section.fromStationId, toStationId: d.section.toStationId },
        reason: d.reason,
      })
    }
  }
  closures.sort((a, b) => compareLevels(b.level, a.level))
  const closedLineIds = [...new Set(closures.map((d) => d.lineId))]

  // The station's own next trains on those lines.
  const trainsKnown = departures !== null && departures.realtime.available
  const horizon = nowNaiveMs + NEXT_TRAINS_HORIZON_MS
  const trains: AlertTrain[] | null = trainsKnown
    ? departures.lines
        .filter((l) => lineIds === null || lineIds.includes(l.lineId))
        .flatMap(({ lineId, directions }) => directions.flatMap((d) => d.trains.map((t) => ({ ...t, lineId }))))
        .filter((t) => Date.parse(`${t.time}Z`) <= horizon)
        .map((t) => ({ ...t, minutesAway: (Date.parse(`${t.time}Z`) - nowNaiveMs) / 60_000 + t.delayMinutes }))
        .sort((a, b) => a.time.localeCompare(b.time) || a.trainNumber - b.trainNumber)
    : null

  if (closures.length > 0) {
    const { level, ...headline } = closures[0]
    const kind = headline.source === "announcement" ? "planned" : "closure"
    return { kind, level, headline, closedLineIds, trains, signature: `${kind}:${headline.id}` }
  }
  const troubled = trains?.filter((t) => t.cancelled || t.delayMinutes >= MINOR_DELAY_MINUTES) ?? []
  if (troubled.length > 0) {
    const severe = troubled.some((t) => t.cancelled || t.delayMinutes >= SEVERE_DELAY_MINUTES)
    return { kind: "trains", level: severe ? "severeDelays" : "minorDelays", closedLineIds, trains, signature: "trains" }
  }

  if (lines.length === 0 || lines.every((l) => l.level === "noService")) {
    return { kind: "noService", level: "noService", closedLineIds, trains, signature: "noService" }
  }
  // Trouble elsewhere on a line that the station's own trains do not show is not the station's news.
  const known = lines.some((l) => l.level === "goodService" || (trainsKnown && isDisruptedLevel(l.level)))
  return known
    ? { kind: "good", level: "goodService", closedLineIds, trains, signature: "good" }
    : { kind: "unknown", level: "unknown", closedLineIds, trains, signature: "unknown" }
}

// --- whether to push ------------------------------------------------------------------

/** A state has to be seen this long before it is pushed (one check cycle at the default cadence). */
export const CONFIRM_MS = 60_000
/** The same station is not pushed again within this, unless a closure got worse, or a train is cancelled or runs after all. */
export const MIN_GAP_MS = 5 * 60_000
/** An all-clear is only worth sending this soon after the trouble was reported; later it just goes quiet. */
export const CLEARED_WINDOW_MS = 6 * 60 * 60_000
/** Badly late trains it takes, among the next ones, to tell of them together. */
export const SEVERAL_LATE_TRAINS = 3
/** How much later than told a train has to get to be news again. */
export const MUCH_LATER_MINUTES = 15
/** A late train closer than this is all but here: too late to do anything about its delay. */
export const LATE_NEWS_MIN_MINUTES_AWAY = 5
/** What was said of a train is kept for this long after, by when it has long gone. */
const TRAIN_MEMORY_MS = 6 * 60 * 60_000

type TrainNews = "cancelled" | "late" | "running"

export type TrainMemory = {
  /** What the device knows of the train. */
  told?: {
    cancelled: boolean
    /** It was cancelled along with its line, and only the closure was told of. */
    withLine?: true
    delayMinutes: number
    at: number
  }
  /** News of it not yet pushed. */
  pending?: { news: TrainNews; since: number }
}

/** What the device was last told about a station, and what may be coming. Kept between checks. */
export type AlertMemory = {
  /** The closure last pushed; absent once an all-clear went out (or nothing was ever pushed). */
  notified?: { signature: string; level: ServiceStatusLevel; at: number }
  /** A change seen but not yet held long enough to push. */
  candidate?: { signature: string; level: ServiceStatusLevel; since: number }
  /** The station's trains that were told of or may be about to, by number and scheduled time. */
  trains?: Record<string, TrainMemory>
  /** When a train was last pushed about. */
  trainsAt?: number
  /** The severe delays told of, until an all-clear. */
  severe?: { maxDelayMinutes: number; at: number }
  /** The last evening-before notice (upcoming.ts), and the works told of, each with the period (naive) it was told for. */
  upcoming?: { evening: string; works: { id: string; level: ServiceStatusLevel; from: number; until: number }[] }
}

/** Trains with news, each kind soonest first. */
export type TrainsPush = {
  type: "trains"
  cancelled: AlertTrain[]
  /** Told of as cancelled, but not so any more. */
  running: AlertTrain[]
  late: AlertTrain[]
  /** Set when the late ones are too many to name. */
  severeDelays?: { maxDelayMinutes: number; lineIds: string[] }
}

export const trainsOf = (push: TrainsPush): AlertTrain[] => [...push.cancelled, ...push.running, ...push.late]

export type AlertPush =
  /** The state's headline. */
  | { type: "disruption" }
  /** The closure, or the severe delays, are over. */
  | { type: "cleared" }
  | TrainsPush

export type AlertDecision = {
  memory: AlertMemory
  /** What to push, when the change is confirmed and worth it. */
  push?: AlertPush
}

/** The memory without what was only brewing, for while a station is not watched. */
export const standingMemory = (memory: AlertMemory | undefined): AlertMemory => {
  const { candidate: _candidate, trains, ...standing } = memory ?? {}
  const told = Object.entries(trains ?? {}).flatMap(([key, { told }]) => (told ? [[key, { told }] as const] : []))
  return told.length > 0 ? { ...standing, trains: Object.fromEntries(told) } : standing
}

/** Closures and the all-clear. Updates `memory`. */
const decideHeadline = (memory: AlertMemory, state: StationAlertState, nowMs: number): "disruption" | "cleared" | undefined => {
  const { notified, severe } = memory

  if (state.kind === "good") {
    if (!notified && !severe) {
      delete memory.candidate
      return undefined
    }
    const candidate =
      memory.candidate?.signature === "good" ? memory.candidate : { signature: "good", level: state.level, since: nowMs }
    memory.candidate = candidate
    if (nowMs - candidate.since < CONFIRM_MS) return undefined
    delete memory.candidate
    delete memory.notified
    delete memory.severe
    return nowMs - Math.max(notified?.at ?? 0, severe?.at ?? 0) <= CLEARED_WINDOW_MS ? "cleared" : undefined
  }

  // Nothing known, nothing scheduled, or trains still late or cancelled: leave what was said standing, for that is no
  // all-clear, and forget what was brewing.
  if (!state.headline) {
    delete memory.candidate
    return undefined
  }

  // The same story, no worse than told: nothing new.
  if (notified && notified.signature === state.signature && compareLevels(state.level, notified.level) <= 0) {
    delete memory.candidate
    return undefined
  }
  const candidate =
    memory.candidate?.signature === state.signature && compareLevels(memory.candidate.level, state.level) === 0
      ? memory.candidate
      : { signature: state.signature, level: state.level, since: nowMs }
  memory.candidate = candidate
  if (nowMs - candidate.since < CONFIRM_MS) return undefined

  // Confirmed. A different story at the same level soon after the last push can wait its turn.
  const worse = !notified || compareLevels(state.level, notified.level) > 0
  if (notified && !worse && nowMs - notified.at < MIN_GAP_MS) return undefined
  delete memory.candidate
  memory.notified = { signature: state.signature, level: state.level, at: nowMs }
  return "disruption"
}

const trainKey = (train: AlertTrain): string => `${train.trainNumber}@${train.time}`

const isBadlyLate = (train: AlertTrain): boolean => !train.cancelled && train.delayMinutes >= SEVERE_DELAY_MINUTES

/** What there is to say of a train to someone who knows what they were told. A delay that comes and goes is not news. */
const newsOf = (train: AlertTrain, told: TrainMemory["told"]): TrainNews | undefined => {
  if (train.cancelled) return told?.cancelled ? undefined : "cancelled"
  // The live feed goes on predicting cancelled trains, so it takes the timetable to say that one runs
  if (told?.cancelled && !told.withLine) return train.confirmed && train.minutesAway > 0 ? "running" : undefined
  if (!isBadlyLate(train) || train.minutesAway < LATE_NEWS_MIN_MINUTES_AWAY) return undefined
  return !told || train.delayMinutes >= told.delayMinutes + MUCH_LATER_MINUTES ? "late" : undefined
}

/** The station's own trains. Updates `memory`. */
const decideTrains = (memory: AlertMemory, state: StationAlertState, canPush: boolean, nowMs: number): TrainsPush | undefined => {
  if (!state.trains) return undefined
  const before = memory.trains ?? {}
  const next: Record<string, TrainMemory> = {}
  for (const [key, { told }] of Object.entries(before)) {
    if (told && nowMs - told.at < TRAIN_MEMORY_MS) next[key] = { told }
  }
  const tell = (train: AlertTrain, withLine = false) => {
    const { cancelled, delayMinutes } = train
    next[trainKey(train)] = { told: { cancelled, ...(withLine && { withLine }), delayMinutes, at: nowMs } }
  }

  const ready: { train: AlertTrain; news: TrainNews }[] = []
  for (const train of state.trains) {
    const key = trainKey(train)
    const told = next[key]?.told
    const news = newsOf(train, told)
    if (!news) continue
    // Cancelled along with its line, which the headline says once it has gone out
    if (news === "cancelled" && state.closedLineIds.includes(train.lineId)) {
      if (memory.notified?.signature === state.signature) tell(train, true)
      continue
    }
    const pending = before[key]?.pending
    const since = pending?.news === news ? pending.since : nowMs
    next[key] = { ...(told && { told }), pending: { news, since } }
    if (nowMs - since >= CONFIRM_MS) ready.push({ train, news })
  }

  const decide = (): TrainsPush | undefined => {
    if (!canPush) return undefined
    const [cancelled, running, newlyLate] = (["cancelled", "running", "late"] as const).map((news) =>
      ready.filter((r) => r.news === news).map((r) => r.train),
    )
    let late = newlyLate
    const allLate = state.trains!.filter(isBadlyLate)
    const maxDelayMinutes = Math.max(0, ...allLate.map((t) => t.delayMinutes))
    const several = allLate.length >= SEVERAL_LATE_TRAINS
    // One more late train is what was said already
    if (several && memory.severe && maxDelayMinutes < memory.severe.maxDelayMinutes + MUCH_LATER_MINUTES) {
      for (const train of late) tell(train)
      late = []
    }
    const lastAt = Math.max(memory.notified?.at ?? 0, memory.trainsAt ?? 0)
    const urgent = cancelled.length + running.length > 0
    if (!urgent && (late.length === 0 || (lastAt > 0 && nowMs - lastAt < MIN_GAP_MS))) return undefined

    memory.trainsAt = nowMs
    for (const train of [...cancelled, ...running]) tell(train)
    if (!several || late.length === 0) {
      for (const train of late) tell(train)
      return { type: "trains", cancelled, running, late }
    }
    for (const train of allLate) tell(train)
    memory.severe = { maxDelayMinutes, at: nowMs }
    const lineIds = [...new Set(allLate.map((t) => t.lineId))]
    return { type: "trains", cancelled, running, late: allLate, severeDelays: { maxDelayMinutes, lineIds } }
  }

  const push = decide()
  if (Object.keys(next).length > 0) memory.trains = next
  else delete memory.trains
  return push
}

/** One push at most: a closure or an all-clear goes first, and the trains wait for the next check. */
export const decideAlert = (previous: AlertMemory | undefined, state: StationAlertState, nowMs: number): AlertDecision => {
  const memory: AlertMemory = { ...(previous ?? {}) }
  // Kept from when single trains were told of as the station's delays or cancellations: nothing to clear
  if (memory.notified?.signature.endsWith(":trains")) delete memory.notified
  if (memory.severe && nowMs - memory.severe.at > CLEARED_WINDOW_MS) delete memory.severe

  const headline = decideHeadline(memory, state, nowMs)
  const trains = decideTrains(memory, state, !headline, nowMs)
  const push = headline ? { type: headline } : trains
  return push ? { memory, push } : { memory }
}
