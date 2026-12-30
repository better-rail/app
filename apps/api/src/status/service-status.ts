/**
 * service-status.ts — derives the network's health (per line) from the GTFS
 * timetable, the SIRI snapshot, Israel Railways' announcements and the check
 * of their timetable against the schedule, the way TfL's status board does.
 *
 * Read-only by construction: the timetable comes through the planner's cached
 * `loadDayTrips` (D1 SELECTs only), the realtime through `getRealtimeSnapshot`
 * (the SIRI poller object, over RPC) and the announced disruptions and the
 * timetable check through service-status/state.ts (the gatherer object, over
 * RPC). Nothing is written back from here; the result is recomputed on demand
 * and cached per isolate for a few seconds. What the status was over time is
 * recorded by the gatherer (service-status/history.ts).
 *
 * `deriveServiceStatus` is pure — feed it trips, a snapshot, announcements and
 * "now" — so the thresholds are testable without a database (see
 * tests/service-status.test.ts and tests/announcements.test.ts).
 */
import { getActiveFeed } from "../db"
import { logNames, logger } from "../logs"
import type { DayTrips, StopNode, TripData } from "../requests/gtfs-route-api"
import { loadTripsAround, serviceDateOf } from "../requests/gtfs-route-api"
import { naiveNowMs } from "../siri/correlate"
import { getRealtimeSnapshot, isSnapshotFresh } from "../siri/snapshot"
import type { SiriSnapshot, TrainRealtime } from "../siri/types"
import {
  type AffectedTrain,
  type Disruption,
  type DisruptionSection,
  type LineStatus,
  MINOR_DELAY_MINUTES,
  SEVERE_DELAY_MINUTES,
  SERVICE_STATUS_LEVELS,
  type ServiceStatusLevel,
  type ServiceStatusSnapshot,
  compareLevels,
  worstLevel,
} from "../types/service-status"
import { toIsoString } from "../utils/gtfs-time"
import { type SnapshotOptions, createSnapshotCache } from "../utils/snapshot-cache"
import { type AnnouncedDisruption, announcedDisruptionsForLine } from "../service-status/extraction"
import { type AnnouncementsState, areOfOneFeed, getAnnouncementsState, getTimetableCheck } from "../service-status/state"
import {
  type ExtraTrain,
  type TimetableCheck,
  type TripCheck,
  lostStops,
  usableTimetableCheck,
} from "../service-status/timetable"
import { type AnnouncedUpdate, updatesAt } from "../service-status/updates"
import { RAIL_LINES, type RailLineDefinition, type RailLineId } from "./lines"

// --- windows ----------------------------------------------------------------------

/** A train about to leave its origin already counts towards the line's status. */
const DEPARTURE_LOOKAHEAD_MS = 30 * 60_000
/** A line with nothing running and nothing leaving within this window has no service. */
const NO_SERVICE_LOOKAHEAD_MS = 90 * 60_000
/** Once at least this many of the running trains are late, delays are "severe" even when each is short. */
const SEVERE_DELAYED_SHARE = 0.5
const SEVERE_DELAYED_MIN_TRAINS = 3
/** Short delays on fewer running trains than this are not the line's news: one train a few minutes late is just a train. */
const MINOR_DELAYED_MIN_TRAINS = 2

// --- trip → line assignment --------------------------------------------------------

const lineByTrainNumber = new Map<number, RailLineId>()
for (const line of RAIL_LINES) {
  for (const trainNumber of line.trainNumbers) lineByTrainNumber.set(trainNumber, line.id)
}

const isOrderedSubsequence = (needle: number[], haystack: number[]): boolean => {
  let at = 0
  for (const id of needle) {
    at = haystack.indexOf(id, at)
    if (at < 0) return false
    at += 1
  }
  return true
}

const lineStationNumbers = new Map<RailLineId, number[]>(RAIL_LINES.map((l) => [l.id, l.stationIds.map(Number)]))

/**
 * A trip with an unlisted train number is placed on the shortest line whose
 * corridor contains its whole stop sequence, in either direction. Short
 * Tel Aviv shuttles fit many lines; the shortest is the most specific.
 */
const matchLineByStops = (trip: TripData): RailLineId | undefined => {
  const stops = trip.stops.map((s) => s.railId)
  if (stops.length < 2) return undefined
  const reversed = [...stops].reverse()
  let best: { id: RailLineId; size: number } | undefined
  for (const line of RAIL_LINES) {
    const corridor = lineStationNumbers.get(line.id) ?? []
    if (!isOrderedSubsequence(stops, corridor) && !isOrderedSubsequence(reversed, corridor)) continue
    if (!best || corridor.length < best.size) best = { id: line.id, size: corridor.length }
  }
  return best?.id
}

/**
 * The line a trip belongs to. The catalogue's explicit numbers first; then, for a four-digit
 * number the catalogue does not list, the same corridor as its base (the thousands digit is a
 * calendar variant — 6xxx Friday, 7xxx Saturday night, 8xxx a one-off, 9xxx the Wednesday reroute —
 * and the last three digits keep the block; see .claude/skills/israel-railways-lines); the stop
 * sequence settles what neither does, and overrides the numeric hint when it says otherwise.
 */
export const assignLine = (trip: TripData): RailLineId | undefined => {
  const listed = lineByTrainNumber.get(trip.trainNumber)
  if (listed) return listed
  // Trip objects live as long as the day's cache; the stop-sequence match is worth remembering per trip.
  if (assignedByStops.has(trip)) return assignedByStops.get(trip)
  const lineId = matchLineByStops(trip) ?? (trip.trainNumber >= 1000 ? lineByTrainNumber.get(trip.trainNumber % 1000) : undefined)
  assignedByStops.set(trip, lineId)
  return lineId
}
const assignedByStops = new WeakMap<TripData, RailLineId | undefined>()

// --- per-trip realtime view ----------------------------------------------------------

export type TripView = {
  trip: TripData
  serviceDate: string
  /** A train Israel Railways runs that the schedule does not know (see service-status/timetable.ts). */
  added?: boolean
  /** The timetable check couldn't look the train up, so it vouches for nothing about it. */
  unchecked?: boolean
  delayMin: number
  cancelled: boolean
  /** Station ids (numbers) of stops the train will skip, in trip order. */
  skipped: number[]
  /** Where the run now ends when SIRI reports a different last stop. */
  curtailedTo?: number
  /** When it leaves the first station it still calls at, by Israel Railways' timetable, when it starts late. */
  lateStartTs?: number
  /** The extra train run in place of what is cancelled of this one. */
  replacement?: ExtraTrain
  /** First stop the train has not reached yet (schedule + delay). */
  nextStop?: StopNode
  /** Scheduled origin departure. */
  startTs: number
  /** Expected destination arrival (schedule + delay), or its replacement's when that is later. */
  endTs: number
}

/**
 * A train as the live feed and Israel Railways' timetable together see it. Either source can
 * cancel it, take stops off it or end it short; delays are the feed's alone.
 */
export const viewTrip = (
  trip: TripData,
  realtime: TrainRealtime | undefined,
  check: TripCheck | undefined,
  nowMs: number,
): TripView => {
  const serviceDate = serviceDateOf(trip)
  const first = trip.stops[0]
  const last = trip.stops[trip.stops.length - 1]
  // Israel Railways trains don't run early; negative predictions are noise (same clamp as the planner).
  const delayMin = Math.max(0, realtime?.latestDelayMin ?? 0)
  const delayMs = delayMin * 60_000
  const cancelled = realtime?.cancelled === true || check?.cancelled === true

  const skipped: number[] = []
  if (!cancelled) {
    for (const stop of trip.stops) {
      if (realtime?.stations[stop.railId]?.status === "cancelled" || check?.skipped?.includes(stop.railId)) {
        skipped.push(stop.railId)
      }
    }
  }

  const liveDest = realtime?.liveDestRailId ?? check?.curtailedTo
  const curtailedTo =
    liveDest !== undefined && liveDest !== last.railId && trip.stops.some((s) => s.railId === liveDest) ? liveDest : undefined

  return {
    trip,
    serviceDate,
    delayMin,
    cancelled,
    skipped,
    curtailedTo,
    lateStartTs: check?.startTs,
    replacement: check?.replacement,
    nextStop: trip.stops.find((s) => s.arrTs + delayMs >= nowMs),
    startTs: first.depTs,
    endTs: Math.max(last.arrTs + delayMs, check?.replacement?.stops.at(-1)?.arrTs ?? 0),
  }
}

const stationId = (railId: number): string => String(railId)

const toAffectedTrain = (view: TripView, status: AffectedTrain["status"]): AffectedTrain => {
  const { trip } = view
  const first = trip.stops[0]
  const last = trip.stops[trip.stops.length - 1]
  const train: AffectedTrain = {
    trainNumber: trip.trainNumber,
    status,
    originStationId: stationId(first.railId),
    destinationStationId: stationId(last.railId),
    departureTime: toIsoString(first.depTs),
    arrivalTime: toIsoString(last.arrTs),
    delayMinutes: view.delayMin,
  }
  if (view.nextStop && status !== "cancelled") train.nextStationId = stationId(view.nextStop.railId)
  if (status === "curtailed" && view.curtailedTo !== undefined) train.actualDestinationStationId = stationId(view.curtailedTo)
  if (status === "skippingStops") train.skippedStationIds = view.skipped.map(stationId)
  return train
}

// --- sections ----------------------------------------------------------------------

/** The contiguous stretch of the line covering every given station, in line order. */
const sectionOf = (line: RailLineDefinition, railIds: Iterable<number>): DisruptionSection | null => {
  let lo = Number.POSITIVE_INFINITY
  let hi = Number.NEGATIVE_INFINITY
  for (const railId of railIds) {
    const at = line.stationIds.indexOf(stationId(railId))
    if (at < 0) continue
    lo = Math.min(lo, at)
    hi = Math.max(hi, at)
  }
  if (!Number.isFinite(lo)) return null
  const stationIds = line.stationIds.slice(lo, hi + 1)
  return { fromStationId: stationIds[0], toStationId: stationIds[stationIds.length - 1], stationIds }
}

/** The whole line as a section. */
const wholeLine = (line: RailLineDefinition): DisruptionSection => ({
  fromStationId: line.stationIds[0],
  toStationId: line.stationIds[line.stationIds.length - 1],
  stationIds: line.stationIds,
})

/** Just the given stations of the line, in line order — for skipped stops, which need not be adjacent. */
const stationsOf = (line: RailLineDefinition, railIds: Iterable<number>): DisruptionSection | null => {
  const wanted = new Set([...railIds].map(stationId))
  const stationIds = line.stationIds.filter((id) => wanted.has(id))
  if (stationIds.length === 0) return null
  return { fromStationId: stationIds[0], toStationId: stationIds[stationIds.length - 1], stationIds }
}

/** The stops of a curtailed run that will not be served: everything after the live destination. */
const unservedStops = (view: TripView): number[] => {
  const at = view.trip.stops.findIndex((s) => s.railId === view.curtailedTo)
  return at < 0 ? [] : view.trip.stops.slice(at + 1).map((s) => s.railId)
}

/** The stations a train is still to call at, its replacement's included. */
const stopsAhead = (view: TripView): number[] => {
  const lost = new Set(lostStops(view.trip, view))
  const next = view.nextStop ? view.trip.stops.indexOf(view.nextStop) : view.trip.stops.length
  const own = view.trip.stops.slice(next).map((s) => s.railId)
  return [...own.filter((id) => !lost.has(id)), ...(view.replacement?.stops.map((s) => s.railId) ?? [])]
}

/** The first station a train still calls at, when its run starts later than scheduled. */
const lateStart = (view: TripView): StopNode | undefined => {
  if (view.cancelled || !view.skipped.includes(view.trip.stops[0].railId)) return undefined
  const lost = new Set(lostStops(view.trip, view))
  return view.trip.stops.find((s) => !lost.has(s.railId))
}

/**
 * The stretch beyond where curtailed trains now end. A single station is named together with the last one before it,
 * for "no service between" the two, and is still the only one flagged.
 */
const beyondCurtailment = (line: RailLineDefinition, view: TripView): DisruptionSection | null => {
  const section = sectionOf(line, unservedStops(view))
  const lastServed = view.curtailedTo === undefined ? -1 : line.stationIds.indexOf(stationId(view.curtailedTo))
  if (!section || section.stationIds.length > 1 || lastServed < 0) return section
  return lastServed < line.stationIds.indexOf(section.fromStationId)
    ? { ...section, fromStationId: line.stationIds[lastServed] }
    : { ...section, toStationId: line.stationIds[lastServed] }
}

const sectionKey = (section: DisruptionSection | null): string =>
  section ? `${section.fromStationId}-${section.toStationId}` : "line"

// --- per-line derivation -----------------------------------------------------------

const lineEcho = (line: RailLineDefinition): LineStatus["line"] => ({
  badge: line.badge,
  color: line.color,
  name: line.name,
  stationIds: line.stationIds,
})

/** Cancelled with nothing in its place. */
const isCancelled = (view: TripView): boolean => view.cancelled && !view.replacement

/** The scheduled stops left without a train: the ones this one no longer makes, but for those its replacement does. */
const uncoveredStops = (view: TripView): number[] => {
  const replaced = new Set(view.replacement?.stops.map((s) => s.railId))
  return lostStops(view.trip, view).filter((id) => !replaced.has(id))
}

const toPartlyCancelledTrain = (view: TripView): AffectedTrain => {
  const { replacement } = view
  const train = toAffectedTrain(
    view,
    view.cancelled ? "cancelled" : view.curtailedTo !== undefined ? "curtailed" : "skippingStops",
  )
  if (view.nextStop && lostStops(view.trip, view).includes(view.nextStop.railId)) delete train.nextStationId
  const start = lateStart(view)
  if (start) {
    train.actualOriginStationId = stationId(start.railId)
    train.actualDepartureTime = toIsoString(view.lateStartTs ?? start.depTs)
  }

  const ids = view.trip.stops.map((s) => s.railId)
  const uncovered = uncoveredStops(view)
  if (uncovered.length > 0) train.skippedStationIds = uncovered.map(stationId)
  const from = ids.indexOf(uncovered[0])
  const to = ids.indexOf(uncovered[uncovered.length - 1])
  // One unbroken stretch; scattered stops are named one by one instead
  if (uncovered.length > 0 && to - from === uncovered.length - 1) {
    train.notRunning = {
      fromStationId: stationId(ids[Math.max(0, from - 1)]),
      toStationId: stationId(ids[Math.min(ids.length - 1, to + 1)]),
    }
  }
  if (replacement) {
    const { stops } = replacement
    train.replacement = {
      trainNumber: replacement.trainNumber,
      originStationId: stationId(stops[0].railId),
      destinationStationId: stationId(stops[stops.length - 1].railId),
      departureTime: toIsoString(stops[0].depTs),
    }
  }
  return train
}

/**
 * Trains cancelled on part of their route. With another train in place of that part it is minor, or nothing at all
 * when that train makes every stop; without one it weighs what a lone cancelled train does. `isSevere` tells of a train
 * whose delay alone is severe.
 */
const partlyCancelledDisruption = (
  line: RailLineDefinition,
  views: TripView[],
  isSevere: (view: TripView) => boolean,
): Disruption => {
  const levelOf = (view: TripView): ServiceStatusLevel => {
    if (!view.replacement || isSevere(view)) return "severeDelays"
    return view.cancelled && uncoveredStops(view).length === 0 ? "goodService" : "minorDelays"
  }
  return {
    id: "skippedStops:partlyCancelled",
    kind: "skippedStops",
    partlyCancelled: true,
    level: worstLevel(views.map(levelOf)) ?? "minorDelays",
    section: stationsOf(line, views.flatMap(uncoveredStops)),
    trains: views.map(toPartlyCancelledTrain),
    source: "realtime",
  }
}

/** What the live feed says is wrong on the line: every disruption the running trains show. */
const realtimeDisruptions = (line: RailLineDefinition, views: TripView[]): Disruption[] => {
  const disruptions: Disruption[] = []

  // Trains Israel Railways runs beyond the schedule (extra trains for an event): worth knowing, nothing wrong.
  const added = views.filter((v) => v.added)
  if (added.length > 0) {
    disruptions.push({
      id: "extraTrains",
      kind: "extraTrains",
      level: "goodService",
      section: null,
      trains: [...added].sort((a, b) => a.startTs - b.startTs).map((v) => toAffectedTrain(v, "added")),
      source: "timetable",
    })
  }

  const active = views.filter((v) => !v.added)
  const running = active.filter((v) => !v.cancelled)
  const cancelled = active.filter(isCancelled)
  // Delays are weighed over every running train, whichever disruption ends up listing it
  const late = running.filter((v) => v.delayMin >= MINOR_DELAY_MINUTES)
  const widespread = late.length >= SEVERE_DELAYED_MIN_TRAINS && late.length / running.length >= SEVERE_DELAYED_SHARE
  const isSevere = (v: TripView): boolean => late.includes(v) && (widespread || v.delayMin >= SEVERE_DELAY_MINUTES)
  // A stretch has no service only when none of the line's trains is still to call there
  const served = new Set(views.flatMap(stopsAhead))

  // Every train on the line is cancelled — nothing runs.
  if (cancelled.length >= 2 && cancelled.length === active.length) {
    const section = wholeLine(line)
    return [
      ...disruptions,
      {
        id: `suspension:${sectionKey(section)}`,
        kind: "suspension",
        level: "suspended",
        section,
        trains: cancelled.map((v) => toAffectedTrain(v, "cancelled")),
        source: "realtime",
      },
    ]
  }

  // Runs starting late or ending short. Two or more ending at the same place, with no other train going on, mean the
  // stretch beyond is unserved; otherwise it is those trains' own trouble.
  const partly = active.filter((v) => v.replacement || lateStart(v))
  const curtailed = running.filter((v) => v.curtailedTo !== undefined && !partly.includes(v))
  const bySection = new Map<string, { section: DisruptionSection | null; views: TripView[] }>()
  for (const view of curtailed) {
    const section = beyondCurtailment(line, view)
    const key = sectionKey(section)
    const group = bySection.get(key) ?? { section, views: [] }
    group.views.push(view)
    bySection.set(key, group)
  }
  for (const [key, group] of bySection) {
    if (group.views.length === 1 || group.views.flatMap(unservedStops).some((id) => served.has(id))) {
      partly.push(...group.views)
      continue
    }
    disruptions.push({
      id: `curtailment:${key}`,
      kind: "curtailment",
      level: "partSuspended",
      section: group.section,
      trains: group.views.map((v) => toAffectedTrain(v, "curtailed")),
      source: "realtime",
    })
  }
  if (partly.length > 0) {
    disruptions.push(
      partlyCancelledDisruption(
        line,
        partly.sort((a, b) => a.startTs - b.startTs),
        isSevere,
      ),
    )
  }

  // Cancelled runs are a severe disruption; two or more with a common stretch no other train serves close that stretch.
  if (cancelled.length > 0) {
    let section: DisruptionSection | null = null
    if (cancelled.length >= 2) {
      const positions = cancelled.map((v) => new Set(v.trip.stops.map((s) => s.railId)))
      const shared = [...positions[0]].filter((railId) => positions.every((p) => p.has(railId)))
      section = sectionOf(
        line,
        shared.filter((railId) => !served.has(railId)),
      )
      if (section && (section.stationIds.length < 2 || section.stationIds.some((id) => served.has(Number(id))))) section = null
    }
    disruptions.push({
      id: `cancellations:${sectionKey(section)}`,
      kind: "cancellations",
      level: section ? "partSuspended" : "severeDelays",
      section,
      trains: cancelled.map((v) => toAffectedTrain(v, "cancelled")),
      source: "realtime",
    })
  }

  // Trains skipping stops: the skipped stations are flagged, service otherwise runs.
  const skipping = running.filter((v) => v.skipped.length > 0 && !partly.includes(v))
  if (skipping.length > 0) {
    const section = stationsOf(
      line,
      skipping.flatMap((v) => v.skipped),
    )
    disruptions.push({
      id: `skippedStops:${sectionKey(section)}`,
      kind: "skippedStops",
      level: skipping.some(isSevere) ? "severeDelays" : "minorDelays",
      section,
      trains: skipping.map((v) => toAffectedTrain(v, "skippingStops")),
      source: "realtime",
    })
  }

  // A lone train a few minutes late is left alone; a badly late one, or a few late ones, are a disruption. A train
  // listed above is not listed again: its delay is given there.
  const listed = new Set([...partly, ...curtailed, ...skipping])
  const delayed = late.filter((v) => !listed.has(v))
  const severe = delayed.some(isSevere)
  if (severe || (delayed.length > 0 && late.length >= MINOR_DELAYED_MIN_TRAINS)) {
    disruptions.push({
      id: "delays",
      kind: "delays",
      level: severe ? "severeDelays" : "minorDelays",
      section: null,
      trains: [...delayed].sort((a, b) => b.delayMin - a.delayMin).map((v) => toAffectedTrain(v, "delayed")),
      source: "realtime",
    })
  }

  return disruptions
}

const isSubset = (inner: string[], outer: string[]): boolean => inner.every((id) => outer.includes(id))

/**
 * The announced disruptions and the live ones on one list. A live disruption the announcement
 * already explains — cancellations, curtailments or a suspension within an announced suspended
 * stretch, trains skipping announced closed stations — folds into it: the announcement gains
 * the trains, the map does not flag the stretch twice. Delays always stay their own.
 */
const mergeDisruptions = (announced: Disruption[], realtime: Disruption[]): Disruption[] => {
  const merged = announced.map((d) => ({ ...d, trains: [...d.trains] }))
  const kept: Disruption[] = []
  for (const d of realtime) {
    const explainedBy =
      d.section === null || d.kind === "delays"
        ? undefined
        : merged.find(
            (a) =>
              a.section !== null &&
              (a.kind === "suspension"
                ? (d.kind !== "skippedStops" || d.partlyCancelled) && isSubset(d.section!.stationIds, a.section.stationIds)
                : d.kind === "skippedStops" && isSubset(d.section!.stationIds, a.section.stationIds)),
          )
    if (explainedBy) explainedBy.trains.push(...d.trains)
    else kept.push(d)
  }
  return [...merged, ...kept].sort((a, b) => compareLevels(b.level, a.level))
}

const deriveLine = (
  line: RailLineDefinition,
  views: TripView[],
  nowMs: number,
  /** What there is to judge the trains by: a fresh SIRI feed, a usable timetable check. */
  sources: { realtime: boolean; timetable: boolean },
  announced: AnnouncedDisruption[],
): LineStatus => {
  const active = views.filter((v) => v.startTs - DEPARTURE_LOOKAHEAD_MS <= nowMs && nowMs <= v.endTs)
  const upcoming = views.filter((v) => v.startTs > nowMs && v.startTs - NO_SERVICE_LOOKAHEAD_MS <= nowMs)
  const hasUpcoming = upcoming.length > 0
  const liveAvailable = sources.realtime || sources.timetable

  const running = active.filter((v) => !v.cancelled)
  const delayed = running.filter((v) => v.delayMin >= MINOR_DELAY_MINUTES)
  const cancelled = active.filter(isCancelled)
  const maxDelayMinutes = running.reduce((max, v) => Math.max(max, v.delayMin), 0)

  const base: Omit<LineStatus, "level" | "disruptions"> = {
    lineId: line.id,
    trains: { active: active.length, delayed: delayed.length, cancelled: cancelled.length, maxDelayMinutes },
    line: lineEcho(line),
  }

  // Nothing scheduled for a while: no service, whatever is announced (there is nothing to disrupt).
  if (active.length === 0 && !hasUpcoming) return { ...base, level: "noService", disruptions: [] }

  const realtime = active.length > 0 && liveAvailable ? realtimeDisruptions(line, active) : []
  const disruptions = mergeDisruptions(announcedDisruptionsForLine(line, announced, nowMs), realtime)

  // An announcement is knowledge whether or not the live feed is up; without either, the line is unknown. Without
  // SIRI, the timetable vouches for good service only when it could look up every train it is judged by.
  if (disruptions.length === 0) {
    const judged = active.length > 0 ? active : upcoming
    const vouched = sources.realtime || (sources.timetable && judged.every((v) => !v.unchecked))
    return { ...base, level: vouched ? "goodService" : "unknown", disruptions }
  }
  return { ...base, level: worstLevel(disruptions.map((d) => d.level)) ?? "goodService", disruptions }
}

// --- the pure derivation ------------------------------------------------------------

export type ServiceStatusInput = {
  trips: DayTrips
  snapshot: SiriSnapshot | null
  /** Israel Railways' announced disruptions (see service-status/announcements.ts); none when the service is off. */
  announced?: AnnouncedDisruption[]
  /** Every change it announced, in passengers' words (same source). */
  updates?: AnnouncedUpdate[]
  /** The updates and the disruptions were read out of the same feed (see service-status/state.ts). */
  areUpdatesOfOneFeed?: boolean
  /** Real UTC time the announcements were last read, for the response. */
  announcementsUpdatedAt?: string | null
  /** Israel Railways' timetable against the schedule (see service-status/timetable.ts); none when the service is off. */
  timetable?: TimetableCheck | null
  /** Naive Israel wall-clock epoch ms (see siri/correlate.ts naiveNowMs). */
  nowNaiveMs: number
  /** Real epoch ms, compared with the snapshot's updatedAt for staleness. */
  nowRealMs: number
  /** The Israel civil date the status is for ("YYYY-MM-DD"). */
  serviceDate: string
}

const emptyCounts = (): Record<ServiceStatusLevel, number> =>
  Object.fromEntries(SERVICE_STATUS_LEVELS.map((level) => [level, 0])) as Record<ServiceStatusLevel, number>

/** The trains Israel Railways runs beyond the schedule, as trips of their own. */
export const extraTrips = (extras: ExtraTrain[]): TripData[] =>
  extras
    .filter((extra) => extra.stops.length >= 2)
    .map((extra) => ({
      tripKey: `${extra.serviceDate}#extra-${extra.trainNumber}`,
      trainNumber: extra.trainNumber,
      stops: extra.stops,
    }))

/** The extra trains run in place of scheduled ones. */
export const replacementTrips = (check: TimetableCheck | null): TripData[] =>
  extraTrips(Object.values(check?.trains ?? {}).flatMap((train) => train.replacement ?? []))

export const deriveServiceStatus = (input: ServiceStatusInput): ServiceStatusSnapshot => {
  const {
    trips,
    snapshot,
    announced = [],
    updates = [],
    areUpdatesOfOneFeed = true,
    announcementsUpdatedAt = null,
    timetable = null,
    nowNaiveMs,
    nowRealMs,
    serviceDate,
  } = input
  const realtimeAvailable = isSnapshotFresh(snapshot, nowRealMs)
  // A stale snapshot's delays and cancellations are hours-old predictions: left out, as the planner does
  const live = realtimeAvailable ? snapshot : null
  const check = usableTimetableCheck(timetable, nowRealMs)
  const timetableAvailable = check !== null
  // Older checks didn't list the trains they couldn't look up
  const unchecked = new Set(check?.unchecked ?? [])

  const viewsByLine = new Map<RailLineId, TripView[]>(RAIL_LINES.map((l) => [l.id, []]))
  for (const trip of trips.values()) {
    if (trip.stops.length < 2) continue
    const lineId = assignLine(trip)
    if (!lineId) continue
    const realtime = live?.trains[`${serviceDateOf(trip)}#${trip.trainNumber}`]
    const view = viewTrip(trip, realtime, check?.trains[trip.tripKey], nowNaiveMs)
    viewsByLine.get(lineId)?.push(unchecked.has(trip.tripKey) ? { ...view, unchecked: true } : view)
  }
  // Trains the timetable runs that the schedule does not know, on whichever line their stops fit. One that replaces
  // a train is shown with that train.
  const replacements = new Set(replacementTrips(check).map((trip) => trip.tripKey))
  for (const trip of extraTrips(check?.extras ?? [])) {
    if (replacements.has(trip.tripKey)) continue
    const lineId = assignLine(trip)
    if (!lineId) continue
    viewsByLine.get(lineId)?.push({ ...viewTrip(trip, undefined, undefined, nowNaiveMs), added: true })
  }

  const lines = RAIL_LINES.map((line) =>
    deriveLine(
      line,
      viewsByLine.get(line.id) ?? [],
      nowNaiveMs,
      { realtime: realtimeAvailable, timetable: timetableAvailable },
      announced,
    ),
  )

  const counts = emptyCounts()
  let network: ServiceStatusLevel = "noService"
  for (const line of lines) {
    counts[line.level] += 1
    if (line.level === "noService") continue
    if (network === "noService" || compareLevels(line.level, network) > 0) network = line.level
  }

  const announcedOnLines = new Set(
    lines.flatMap((line) => line.disruptions.filter((d) => d.source === "announcement").map((d) => d.id)),
  )

  return {
    schemaVersion: 1,
    generatedAt: new Date(nowRealMs).toISOString(),
    serviceDate,
    realtime: { available: realtimeAvailable, updatedAt: snapshot ? new Date(snapshot.updatedAt).toISOString() : null },
    announcements: { updatedAt: announcementsUpdatedAt },
    timetable: { checkedAt: timetable ? new Date(timetable.updatedAt).toISOString() : null, available: timetableAvailable },
    network: { level: network, counts },
    lines,
    updates: updatesAt(updates, announced, nowNaiveMs, areUpdatesOfOneFeed, announcedOnLines),
  }
}

// --- the request-facing wrapper ------------------------------------------------------

const STATUS_CACHE_TTL_MS = 10_000

/** Where the gatherer's findings are read from: over RPC, except by the gatherer itself (its own storage). */
export type GathererSources = {
  announcements: () => Promise<AnnouncementsState | null>
  timetable: () => Promise<TimetableCheck | null>
}

const rpcSources: GathererSources = { announcements: getAnnouncementsState, timetable: getTimetableCheck }

/** Everything the status is derived from, as of now. Null when there is no active feed. */
export const loadServiceStatusInput = async (
  sources: GathererSources = rpcSources,
): Promise<Required<ServiceStatusInput> | null> => {
  const feed = await getActiveFeed()
  if (!feed) {
    logger.error(logNames.gtfs.noActiveFeed)
    return null
  }

  const nowRealMs = Date.now()
  const nowNaiveMs = naiveNowMs()
  const serviceDate = toIsoString(nowNaiveMs).slice(0, 10)

  const [trips, snapshot, announcements, timetable] = await Promise.all([
    loadTripsAround(feed.feedId, nowNaiveMs),
    getRealtimeSnapshot(),
    sources.announcements(),
    sources.timetable(),
  ])

  return {
    trips,
    snapshot,
    announced: announcements?.disruptions ?? [],
    // Missing until they are first read
    updates: announcements?.updates ?? [],
    areUpdatesOfOneFeed: !announcements || areOfOneFeed(announcements),
    announcementsUpdatedAt: announcements?.fetchedAt ?? null,
    // Trip ids mean nothing outside their feed: right after a feed swap, a check of the previous one would name none
    // of these trips, and so seem to confirm the trains it had found cancelled.
    timetable: timetable?.feedId === feed.feedId ? timetable : null,
    nowNaiveMs,
    nowRealMs,
    serviceDate,
  }
}

const computeServiceStatus = async (): Promise<ServiceStatusSnapshot | null> => {
  const input = await loadServiceStatusInput()
  return input && deriveServiceStatus(input)
}

const statusCache = createSnapshotCache("service-status", STATUS_CACHE_TTL_MS, computeServiceStatus)

/**
 * The current status, recomputed at most every few seconds. Null when there is no active feed. `shared` also takes
 * the one another isolate of the data centre derived (utils/snapshot-cache.ts).
 */
export const getServiceStatus = (options?: SnapshotOptions): Promise<ServiceStatusSnapshot | null> =>
  statusCache.get("network", options)

/** Tests: drop the cached status. */
export const invalidateServiceStatusCache = (options?: SnapshotOptions) => statusCache.clear(options)
