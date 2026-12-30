/**
 * severe.ts — whether a line is in severe trouble, and whether a device has yet to hear of it. Pure.
 *
 * One late or cancelled train is not worth a push, however late: only several of a line's trains at once are. The
 * device is told once, and not again until the line has been calm for a while.
 */
import type { TripData } from "../requests/gtfs-route-api"
import { towards } from "../status/departures"
import { assignLine } from "../status/service-status"
import type { LineStatus } from "../types/service-status"

export const SEVERELY_LATE_MINUTES = 25
/** This many badly late or cancelled trains at once are severe delays, fewer on a line with a train an hour. Never one. */
const SEVERAL_TRAINS = 3
const SEVERAL_HOURLY_TRAINS = 2
const HOUR_MS = 60 * 60_000
/** It has to last this long before it is pushed (one check cycle at the default cadence). */
export const CONFIRM_MS = 60_000
/** Once told of, a line is news again only after this long without severe delays. */
export const CALM_MS = 2 * 60 * 60_000
/** `lastAt` is only written down this often, to spare a storage write a minute, so the calm lasts up to this much longer. */
const REFRESH_MS = 10 * 60_000

export type SevereDelays = {
  lineId: string
  cancelled: number
  /** 0 when the trains are all cancelled. */
  maxDelayMinutes: number
}

/** The lines scheduled to run more than a train an hour in some direction, on average over the hour before now and the one after. */
export const frequentLines = (trips: Iterable<TripData>, nowNaiveMs: number): Set<string> => {
  const departures = new Map<string, number>()
  const frequent = new Set<string>()
  for (const trip of trips) {
    const start = trip.stops[0]?.depTs
    if (start === undefined || start <= nowNaiveMs - HOUR_MS || start > nowNaiveMs + HOUR_MS) continue
    const lineId = assignLine(trip)
    if (!lineId) continue
    const key = `${lineId}>${towards(trip, lineId)}`
    const count = (departures.get(key) ?? 0) + 1
    departures.set(key, count)
    if (count > 2) frequent.add(lineId)
  }
  return frequent
}

/** The line's severe delays now, if it has any. Trains cancelled on part of their route, or by announced works, are not counted. */
export const severeDelaysOn = (line: LineStatus, isFrequent: boolean): SevereDelays | undefined => {
  const cancelled = new Set<string>()
  const late = new Map<string, number>()
  for (const d of line.disruptions) {
    for (const train of d.trains) {
      const key = `${train.trainNumber}@${train.departureTime}`
      if (train.status === "cancelled") {
        if (d.source !== "announcement" && !d.partlyCancelled) cancelled.add(key)
      } else if (train.delayMinutes >= SEVERELY_LATE_MINUTES) {
        late.set(key, train.delayMinutes)
      }
    }
  }
  if (cancelled.size + late.size < (isFrequent ? SEVERAL_TRAINS : SEVERAL_HOURLY_TRAINS)) return undefined
  return { lineId: line.lineId, cancelled: cancelled.size, maxDelayMinutes: Math.max(0, ...late.values()) }
}

/** Per line: since when it is severe, or, once the device was told, when it last was. */
export type SevereMemory = Record<string, { since: number } | { toldAt: number; lastAt: number }>

/** The memory brought up to date, and which of the severe lines the device has yet to hear of. */
export const decideSevere = (
  before: SevereMemory,
  severeLineIds: string[],
  nowMs: number,
): { memory: SevereMemory; news: string[] } => {
  const memory: SevereMemory = {}
  const news: string[] = []
  for (const [lineId, m] of Object.entries(before)) {
    if ("toldAt" in m && nowMs - m.lastAt <= CALM_MS + REFRESH_MS) memory[lineId] = m
  }
  for (const lineId of severeLineIds) {
    const told = memory[lineId]
    if (told && "toldAt" in told) {
      if (nowMs - told.lastAt >= REFRESH_MS) memory[lineId] = { ...told, lastAt: nowMs }
      continue
    }
    const m = before[lineId]
    const since = m && "since" in m ? m.since : nowMs
    memory[lineId] = { since }
    if (nowMs - since >= CONFIRM_MS) news.push(lineId)
  }
  return { memory, news }
}
