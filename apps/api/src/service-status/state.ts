/**
 * state.ts — what the service-status gatherer publishes: the announced
 * disruptions and the timetable check.
 *
 * The gatherer (status-do.ts, a singleton Durable Object) writes them to its
 * own storage; the API reads them over RPC with a short per-isolate cache (as
 * siri/snapshot.ts reads the SIRI poller's snapshot) and lays them over the
 * lines in status/service-status.ts. No gatherer, nothing published yet, or a
 * stale value all mean "nothing known from that source" — the status is then
 * whatever the other sources say.
 */
import { logNames, logger } from "../logs"
import { isRuntimeBound, runtime } from "../runtime"
import type { AnnouncedDisruption, AnnouncementItem } from "./extraction"
import type { TimetableCheck } from "./timetable"
import type { AnnouncedUpdate } from "./updates"

/** The gatherer Durable Object's name — there is exactly one. */
export const STATUS_NAME = "status"

/** Storage keys inside the gatherer. */
export const ANNOUNCEMENTS_KEY = "status:announcements"
export const TIMETABLE_KEY = "status:timetable"
export const TIMETABLE_DETAILS_KEY = "status:timetable-details"

const READ_CACHE_TTL_MS = 10_000

/** How long a reading of the announcements stands in for the ones that fail after it. */
export const ANNOUNCEMENTS_MAX_AGE_MS = 3 * 24 * 60 * 60_000

/** The parts of the announcements that come from other endpoints than the feed itself. */
export type AnnouncementExtras = {
  popups: AnnouncementItem[]
  /** Real UTC time the pop-ups were fetched; missing until they are. */
  popupsAt?: string
  /** The text of the updates' pages, by update id. */
  pages: Record<string, string>
  /** Real UTC time the pages were fetched, and what the updates were then: a fingerprint by update id; null until they are. */
  pagesAt: string | null
  pagesFor: Record<string, string> | null
}

export type AnnouncementsState = {
  /** Of the feed the disruptions came from (see announcements.ts fingerprintOf); empty when they have to be read again. */
  fingerprint: string
  /** Real UTC time of the last poll the disruptions were right for. */
  fetchedAt: string
  /** Real UTC time the model last read the feed (unchanged feeds keep it). */
  extractedAt: string
  model: string
  disruptions: AnnouncedDisruption[]
  /** Every announced change, for the Updates tab. Missing until first read. */
  updates?: AnnouncedUpdate[]
  /** Of the feed the updates came from: the two readings succeed and fail apart. */
  updatesFingerprint?: string
  /** Real UTC time of the last poll the updates were right for. */
  updatesFetchedAt?: string
  /** What the last poll fetched beside the feed, which stands in when the next one cannot (see announcements.ts). */
  extras?: AnnouncementExtras
  /** The feed the disruptions came from, for the debug route. */
  items: { id: string; header: string }[]
}

/** Raised when what is asked of the model for the updates changes, for a feed that did not to be read again. */
const UPDATES_READING = 3

/** What `updatesFingerprint` is for a feed read by a model. */
export const updatesFingerprintOf = (model: string, fingerprint: string): string => `${model}:${UPDATES_READING}:${fingerprint}`

/** The disruptions and the updates were read out of the same feed, so what one says of an announcement goes for the other. */
export const areOfOneFeed = (state: AnnouncementsState): boolean =>
  state.fingerprint !== "" && Boolean(state.updatesFingerprint?.endsWith(`:${state.fingerprint}`))

const gatherer = () => runtime().STATUS.getByName(STATUS_NAME)

/** A value read from the gatherer a few times a minute at most; null outside a Worker or when the read fails. */
const cachedRead = <T>(read: () => Promise<T | null>, log: string) => {
  let cache: { promise: Promise<T | null>; expiresAt: number } | undefined
  return (): Promise<T | null> => {
    const now = Date.now()
    if (cache && cache.expiresAt > now) return cache.promise
    const promise = (async () => {
      if (!isRuntimeBound()) return null
      try {
        return await read()
      } catch (error) {
        logger.error(log, { error })
        return null
      }
    })()
    cache = { promise, expiresAt: now + READ_CACHE_TTL_MS }
    return promise
  }
}

/** The announced disruptions, for the status derivation. */
export const getAnnouncementsState = cachedRead<AnnouncementsState>(
  () => gatherer().getAnnouncements(),
  logNames.announcements.readFailed,
)

/** The latest timetable check, for the status derivation. */
export const getTimetableCheck = cachedRead<TimetableCheck>(
  () => gatherer().getTimetableCheck(),
  logNames.timetableCheck.readFailed,
)
