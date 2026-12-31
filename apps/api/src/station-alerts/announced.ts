/**
 * announced.ts — which of Israel Railways' announcements and pop-ups a device has yet to hear of, and whom they
 * concern. Pure. The announcements are those of the apps' Updates tab (service-status/updates.ts), so what is not a
 * change to the service (refunds, vouchers) never gets here.
 */
import { type UpdateWindow, validityOf, windowEndMs, windowStartMs } from "../service-status/extraction"
import type { AnnouncementsState } from "../service-status/state"
import type { ServiceUpdate } from "../types/service-status"
import type { DayType } from "../types/station-alerts"
import { currentDayType } from "./day-type"
import { touchesDays } from "./upcoming"

const DAY_MS = 24 * 60 * 60_000
/** How long an announcement that is gone is remembered, in case it comes back. */
const FORGET_MS = 60 * DAY_MS

/** What is not going on right now waits for the day: from and until, in hours. */
const DAYTIME = [8, 22]

const isPopup = (sourceId: string): boolean => sourceId.startsWith("popup-")

export type Announcement = {
  update: ServiceUpdate
  windows: UpdateWindow[]
  /** The stations Israel Railways tagged it with, and the ones it closes. */
  stationIds: string[]
  sourceIds: string[]
  /** About something going on, as against what was planned. */
  isIncident: boolean
}

/** The updates the apps list now, with what tells whom they concern. Undefined while the updates have yet to be read. */
export const announcementsNow = (updates: ServiceUpdate[], state: AnnouncementsState | null): Announcement[] | undefined => {
  if (!state?.updates) return undefined
  const announced = new Map(state.updates.map((u) => [u.id, u]))
  return updates.flatMap((update) => {
    // The two are read apart, and may be a reading apart for a moment
    const u = announced.get(update.id)
    if (!u) return []
    return {
      update,
      windows: u.windows,
      stationIds: [...new Set([...update.closedStationIds, ...(u.taggedStationIds ?? [])])],
      // The model may leave out where it read it
      sourceIds: u.sourceIds.length > 0 ? u.sourceIds : [u.id],
      isIncident: u.isFault || u.sourceIds.some(isPopup),
    }
  })
}

/**
 * What an announcement is known by from one reading of the feed to the next. Israel Railways reuses an item for the
 * next works, so an item is known by its days too: new dates are news, a new wording is not. A pop-up is one of a kind.
 */
const keyOf = (sourceId: string, w: UpdateWindow): string =>
  isPopup(sourceId) ? sourceId : `${sourceId}@${w.from?.slice(0, 10) ?? ""}`

const hasBegun = (w: UpdateWindow, nowNaiveMs: number): boolean => windowStartMs(w) <= nowNaiveMs

/** By key: when it was last announced, and when the device was told of it, if it was. */
export type AnnouncedMemory = Record<string, { seenAt: number; toldAt?: number }>

/** The first period, of those not over, that the device does not know from any of the items. */
export const newPeriod = (memory: AnnouncedMemory, a: Announcement, nowNaiveMs: number): UpdateWindow | undefined =>
  a.windows.find((w) => (w.to === null || windowEndMs(w) > nowNaiveMs) && !a.sourceIds.some((id) => keyOf(id, w) in memory))

export const canTellNow = (a: Announcement, period: UpdateWindow, nowNaiveMs: number): boolean => {
  const hour = new Date(nowNaiveMs).getUTCHours()
  return (a.isIncident && hasBegun(period, nowNaiveMs)) || (hour >= DAYTIME[0] && hour < DAYTIME[1])
}

/** The update as it reads for that period of it. */
export const updateDuring = ({ update }: Announcement, period: UpdateWindow, nowNaiveMs: number): ServiceUpdate => ({
  ...update,
  status: hasBegun(period, nowNaiveMs) ? "current" : "upcoming",
  validity: validityOf(period),
})

/** A followed station and the lines followed there. */
export type Followed = { stationId: string; lineIds: string[]; dayTypes?: DayType[] | null }

/**
 * The followed station the announcement concerns during that period of it, if any: one it names, or else one on a line
 * it names. One that names neither concerns everyone, unless it is about a station we cannot tell.
 */
export const stationConcerned = (
  a: Announcement,
  period: UpdateWindow,
  followed: Followed[],
  nowNaiveMs: number,
): string | undefined => {
  // The small hours of Friday are no day of planned works (upcoming.ts), but an incident then is Thursday night's
  const isNow = a.isIncident && hasBegun(period, nowNaiveMs)
  const travelling = followed.filter(
    ({ dayTypes }) => !dayTypes || touchesDays(period, dayTypes) || (isNow && dayTypes.includes(currentDayType(nowNaiveMs))),
  )
  const { lineIds, category } = a.update
  const concerned =
    travelling.find((f) => a.stationIds.includes(f.stationId)) ??
    travelling.find((f) => f.lineIds.some((id) => lineIds.includes(id))) ??
    (a.stationIds.length === 0 && lineIds.length === 0 && category !== "station" ? travelling[0] : undefined)
  return concerned?.stationId
}

const keysOf = (a: Announcement): string[] => a.sourceIds.flatMap((id) => a.windows.map((w) => keyOf(id, w)))

/** What the device was told of, every period of it included. */
export const rememberTold = (memory: AnnouncedMemory, a: Announcement, nowMs: number): AnnouncedMemory => ({
  ...memory,
  ...Object.fromEntries(keysOf(a).map((key) => [key, { seenAt: nowMs, toldAt: nowMs }])),
})

/** What is announced now, but for what the device has still to be told of. */
export const rememberSeen = (
  memory: AnnouncedMemory,
  announcements: Announcement[],
  untold: Announcement[],
  nowMs: number,
): AnnouncedMemory => {
  const waiting = new Set(untold.flatMap(keysOf))
  const next = { ...memory }
  for (const key of announcements.flatMap(keysOf)) {
    const known = next[key]
    if (!known && waiting.has(key)) continue
    // Once a day is enough, to spare a storage write a minute
    if (!known || nowMs - known.seenAt >= DAY_MS) next[key] = { ...known, seenAt: nowMs }
  }
  return next
}

export const forgetOld = (memory: AnnouncedMemory, nowMs: number): AnnouncedMemory =>
  Object.fromEntries(Object.entries(memory).filter(([, { seenAt }]) => nowMs - seenAt < FORGET_MS))

/** Whether the device was told of one of the items within the last day, which makes tonight's reminder one too many. */
export const wasJustTold = (memory: AnnouncedMemory, sourceIds: string[], nowMs: number): boolean =>
  Object.entries(memory).some(
    ([key, { toldAt }]) =>
      toldAt !== undefined && nowMs - toldAt < DAY_MS && sourceIds.some((id) => key === id || key.startsWith(`${id}@`)),
  )
