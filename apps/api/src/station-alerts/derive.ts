/**
 * derive.ts — what a subscribed station is going through, and whether that is
 * worth a push. Pure: feed it the status snapshot and the station's departures
 * to decide whether to notify the rider.
 */
import type { Disruption, LineStatus, LocalizedText, ServiceStatusLevel, ServiceStatusSnapshot } from "../types/service-status"
import { MINOR_DELAY_MINUTES, SEVERE_DELAY_MINUTES, compareLevels, isDisruptedLevel } from "../types/service-status"
import type { StationDeparture, StationDepartures } from "../types/station-departures"

// --- the station's state --------------------------------------------------------------

/** How far ahead the station's own trains count. */
const NEXT_TRAINS_HORIZON_MS = 60 * 60_000

export type StationAlertKind = "good" | "trains" | "closure" | "planned" | "noService" | "unknown"

export type AlertHeadline = {
  id: string
  lineId: string
  kind: Disruption["kind"]
  source: Disruption["source"]
  section: { fromStationId: string; toStationId: string } | null
  reason?: LocalizedText
}

export type AlertTrain = Pick<
  StationDeparture,
  "trainNumber" | "time" | "destinationStationId" | "delayMinutes" | "cancelled" | "partlyCancelled" | "confirmed"
> & {
  lineId: string
  /** Includes the current delay. */
  minutesAway: number
}

export type StationAlertState = {
  kind: StationAlertKind
  level: ServiceStatusLevel
  headline?: AlertHeadline
  closedLineIds: string[]
  /** Null means unavailable, whereas an empty list means no departures. */
  trains: AlertTrain[] | null
  /** Stable while the situation is the same; a change means there is something new to say. */
  signature: string
}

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
export const MIN_GAP_MS = 5 * 60_000
/** An all-clear is only worth sending this soon after the trouble was reported; later it just goes quiet. */
export const CLEARED_WINDOW_MS = 6 * 60 * 60_000
export const SEVERAL_LATE_TRAINS = 3
export const MUCH_LATER_MINUTES = 15
/** A delay warning is too late to help when the train is about to arrive. */
export const LATE_NEWS_MIN_MINUTES_AWAY = 5
/** How long a station leaves a train's news to one the train reaches earlier, before telling it itself. */
export const EARLIER_STATION_MS = 3 * 60_000
const TRAIN_MEMORY_MS = 6 * 60 * 60_000

type TrainNews = "cancelled" | "late" | "running"

type TrainNote = { cancelled: boolean; delayMinutes: number; at: number }

export type TrainMemory = {
  /** What this station is done with, pushed or not. */
  told?: TrainNote & {
    /** The closure alert already covered this cancellation. */
    withLine?: true
    /** Only this station's stop was cancelled, which says nothing about the train elsewhere. */
    partly?: true
  }
  /** What the rider heard here that holds wherever the train calls, so the device's other stations need not repeat it. */
  shared?: TrainNote
  pending?: { news: TrainNews; since: number }
}

/** What the device was last told about a station, and what may be coming. Kept between checks. */
export type AlertMemory = {
  notified?: { signature: string; level: ServiceStatusLevel; at: number }
  /** A change seen but not yet held long enough to push. */
  candidate?: { signature: string; level: ServiceStatusLevel; since: number }
  trains?: Record<string, TrainMemory>
  trainsAt?: number
  severe?: { maxDelayMinutes: number; at: number }
  /** The last evening-before notice (upcoming.ts), and the works told of, each with the period (naive) it was told for. */
  upcoming?: { evening: string; works: { id: string; level: ServiceStatusLevel; from: number; until: number }[] }
}

/** Another station the same device follows: what it was told there, and how things stand when it is watched today. */
export type OtherStation = { memory: AlertMemory; state?: StationAlertState }

export type TrainsPush = {
  type: "trains"
  cancelled: AlertTrain[]
  running: AlertTrain[]
  late: AlertTrain[]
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

/** Time outside the subscription schedule cannot count toward confirmation. */
export const standingMemory = (memory: AlertMemory | undefined): AlertMemory => {
  const { candidate: _candidate, trains, ...standing } = memory ?? {}
  const told = Object.entries(trains ?? {}).flatMap(([key, { pending: _pending, ...kept }]) =>
    kept.told ? [[key, kept] as const] : [],
  )
  return told.length > 0 ? { ...standing, trains: Object.fromEntries(told) } : standing
}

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

  // Missing data or lingering delays cannot confirm a recovery.
  if (!state.headline) {
    delete memory.candidate
    return undefined
  }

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

const newsOf = (train: AlertTrain, told: TrainMemory["told"]): TrainNews | undefined => {
  if (train.cancelled) return told?.cancelled ? undefined : "cancelled"
  // The live feed can still predict cancelled trains. Only the timetable confirms reinstatement.
  if (told?.cancelled && !told.withLine) return train.confirmed && train.minutesAway > 0 ? "running" : undefined
  if (!isBadlyLate(train) || train.minutesAway < LATE_NEWS_MIN_MINUTES_AWAY) return undefined
  return !told || train.delayMinutes >= told.delayMinutes + MUCH_LATER_MINUTES ? "late" : undefined
}

/** The last thing the device heard of a train at any station. A number names one train within the memory's hours. */
const lastShared = (trainNumber: number, memories: AlertMemory[], nowMs: number): TrainNote | undefined =>
  memories
    .flatMap(({ trains }) => Object.entries(trains ?? {}))
    .flatMap(([key, { shared }]) => (shared && key.startsWith(`${trainNumber}@`) ? [shared] : []))
    .filter((shared) => nowMs - shared.at < TRAIN_MEMORY_MS)
    .sort((a, b) => b.at - a.at)[0]

/** What a station's news of a train is measured against. A stop it skipped is that station's own story until served again. */
const knownOf = (train: AlertTrain, told: TrainMemory["told"], shared: TrainNote | undefined): TrainMemory["told"] => {
  if (train.partlyCancelled || told?.partly) return told
  return shared && (!told || shared.at > told.at) ? shared : told
}

/** Whether another station the train reaches earlier has the same news to tell. */
const isNewsEarlier = (train: AlertTrain, news: TrainNews, shared: TrainNote | undefined, others: OtherStation[]): boolean =>
  !train.partlyCancelled &&
  others.some(({ memory, state }) =>
    state?.trains?.some(
      (t) =>
        t.trainNumber === train.trainNumber &&
        t.time < train.time &&
        !t.partlyCancelled &&
        newsOf(t, knownOf(t, memory.trains?.[trainKey(t)]?.told, shared)) === news &&
        !(news === "cancelled" && state.closedLineIds.includes(t.lineId)),
    ),
  )

const decideTrains = (
  memory: AlertMemory,
  state: StationAlertState,
  canPush: boolean,
  nowMs: number,
  others: OtherStation[],
): TrainsPush | undefined => {
  if (!state.trains) return undefined
  const before = memory.trains ?? {}
  const next: Record<string, TrainMemory> = {}
  for (const [key, { pending: _pending, ...kept }] of Object.entries(before)) {
    if (kept.told && nowMs - kept.told.at < TRAIN_MEMORY_MS) next[key] = kept
  }
  /** Done with a train at this station, whether or not the rider heard of it. */
  const settle = (train: AlertTrain, withLine = false) => {
    const { cancelled, partlyCancelled: partly, delayMinutes } = train
    next[trainKey(train)] = {
      ...next[trainKey(train)],
      told: { cancelled, ...(withLine && { withLine }), ...(partly && { partly }), delayMinutes, at: nowMs },
      pending: undefined,
    }
  }
  /** The rider hears of a train, which counts at the other stations too unless it is about this stop alone. */
  const tell = (train: AlertTrain) => {
    const { cancelled, partlyCancelled, delayMinutes } = train
    const key = trainKey(train)
    const wasSkipped = next[key]?.told?.partly
    settle(train)
    if (!partlyCancelled && !wasSkipped) next[key].shared = { cancelled, delayMinutes, at: nowMs }
  }

  const ready: { train: AlertTrain; news: TrainNews }[] = []
  for (const train of state.trains) {
    const key = trainKey(train)
    const shared = lastShared(train.trainNumber, [memory, ...others.map((o) => o.memory)], nowMs)
    const known = knownOf(train, next[key]?.told, shared)
    const news = newsOf(train, known)
    if (!news) continue
    if (news === "cancelled" && state.closedLineIds.includes(train.lineId)) {
      if (memory.notified?.signature === state.signature) settle(train, true)
      continue
    }
    const pending = before[key]?.pending
    // What was seen before the rider last heard of the train does not confirm what is new since
    const since = pending?.news === news && pending.since > (known?.at ?? -1) ? pending.since : nowMs
    next[key] = { ...next[key], pending: { news, since } }
    // Its confirmation runs on meanwhile, so that the news goes out at once if the earlier station drops it
    if (nowMs - since < EARLIER_STATION_MS && isNewsEarlier(train, news, shared, others)) continue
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
    if (several && memory.severe && maxDelayMinutes < memory.severe.maxDelayMinutes + MUCH_LATER_MINUTES) {
      for (const train of late) settle(train)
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
    for (const train of allLate) {
      if (late.includes(train)) tell(train)
      else settle(train)
    }
    memory.severe = { maxDelayMinutes, at: nowMs }
    const lineIds = [...new Set(allLate.map((t) => t.lineId))]
    return { type: "trains", cancelled, running, late: allLate, severeDelays: { maxDelayMinutes, lineIds } }
  }

  const push = decide()
  if (Object.keys(next).length > 0) memory.trains = next
  else delete memory.trains
  return push
}

/** `others` are the device's other stations: a train calling at several of them is told of once. */
export const decideAlert = (
  previous: AlertMemory | undefined,
  state: StationAlertState,
  nowMs: number,
  others: OtherStation[] = [],
): AlertDecision => {
  const memory: AlertMemory = { ...(previous ?? {}) }
  // Legacy single-train alerts used station-wide signatures and need no all-clear.
  if (memory.notified?.signature.endsWith(":trains")) delete memory.notified
  if (memory.severe && nowMs - memory.severe.at > CLEARED_WINDOW_MS) delete memory.severe

  const headline = decideHeadline(memory, state, nowMs)
  const trains = decideTrains(memory, state, !headline, nowMs, others)
  const push = headline ? { type: headline } : trains
  return push ? { memory, push } : { memory }
}
