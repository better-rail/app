/**
 * service-status.ts — the contract between the server and the app's Service
 * Status screen (line list, network map and the per-line details sheet).
 *
 * Two sources feed it, both read-only:
 *
 * - realtime: the GTFS timetable in Postgres laid over with the SIRI snapshot
 *   the poller keeps in redis — delays, cancellations, curtailments and skipped
 *   stops, train by train (status/service-status.ts);
 * - announcements: Israel Railways' published service updates, turned into
 *   planned disruptions (works, closures, suspensions) by an LLM in the
 *   service-status service and kept in redis until the announcement goes away
 *   (service-status/announcements.ts). These carry a reason and, when Israel
 *   Railways offers one, alternative transport;
 * - timetable: Israel Railways' own timetable compared with the GTFS schedule by
 *   the same service (service-status/timetable.ts) — trains gone missing count
 *   as cancelled, trains with fewer stops as skipping them, trains the schedule
 *   does not know as extra.
 *
 * Nothing is persisted here — the response is recomputed (and briefly cached)
 * on demand.
 *
 * Station ids are the app's canonical Israel-Railways "3700"-style ids, as
 * strings, so the client can label them with `stations.ts` in any language.
 * Times are the planner's naive wall-clock ISO strings ("YYYY-MM-DDTHH:MM:SS"),
 * the same convention the timetable search uses.
 *
 * The app keeps a mirror of these types in
 * apps/mobile/src/services/api/service-status.types.ts — keep them in sync.
 */
import { z } from "zod"

/** Ordered from healthiest to most disrupted; `unknown` sorts last. */
export const SERVICE_STATUS_LEVELS = [
  "goodService",
  "minorDelays",
  "severeDelays",
  "partSuspended",
  "suspended",
  "noService",
  "unknown",
] as const

export type ServiceStatusLevel = (typeof SERVICE_STATUS_LEVELS)[number]

export const DISRUPTION_KINDS = ["delays", "cancellations", "skippedStops", "curtailment", "suspension", "extraTrains"] as const

export type DisruptionKind = (typeof DISRUPTION_KINDS)[number]

/** Where a disruption was seen: the live feed, an Israel Railways announcement, or their timetable vs the schedule. */
export const DISRUPTION_SOURCES = ["realtime", "announcement", "timetable"] as const

export type DisruptionSource = (typeof DISRUPTION_SOURCES)[number]

/** The ways Israel Railways offers around a disruption. */
export const TRANSPORT_MODES = ["shuttle", "bus", "train", "lightRail", "other"] as const

export type TransportMode = (typeof TRANSPORT_MODES)[number]

export const AFFECTED_TRAIN_STATUSES = ["delayed", "cancelled", "curtailed", "skippingStops", "added"] as const

export type AffectedTrainStatus = (typeof AFFECTED_TRAIN_STATUSES)[number]

/** Delay thresholds (minutes), shared with the tests and mirrored in the app's copy. */
export const MINOR_DELAY_MINUTES = 7
export const SEVERE_DELAY_MINUTES = 15

const StationId = z.string().regex(/^\d+$/)
const NaiveIso = z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/)

/**
 * On a period: Israel Railways gave the hour it starts or ends at. Without it only the day, or the part of it, was
 * given ("מוצ"ש"), and the hour is this system's reading of that: not one to show.
 */
const GivenTimes = { fromTimeGiven: z.literal(true).optional(), toTimeGiven: z.literal(true).optional() }

/** A sentence in every language the app speaks; the app picks the user's. */
export const LocalizedTextSchema = z.object({
  he: z.string(),
  en: z.string(),
  ru: z.string(),
  ar: z.string(),
})

export const AffectedTrainSchema = z.object({
  trainNumber: z.number().int().nonnegative(),
  status: z.enum(AFFECTED_TRAIN_STATUSES),
  originStationId: StationId,
  destinationStationId: StationId,
  /** Scheduled departure from the origin / arrival at the destination. */
  departureTime: NaiveIso,
  arrivalTime: NaiveIso,
  /** Whole minutes late, clamped to >= 0 (Israel Railways trains never run early). */
  delayMinutes: z.number().int().nonnegative(),
  /** The next scheduled stop the train has not reached yet, when it is on its way. */
  nextStationId: StationId.optional(),
  /** For curtailed runs: where the train now terminates instead of `destinationStationId`. */
  actualDestinationStationId: StationId.optional(),
  /** For partly cancelled runs that start late: where and when (not counting delays) the train now sets out, instead of the origin. */
  actualOriginStationId: StationId.optional(),
  actualDepartureTime: NaiveIso.optional(),
  /**
   * For runs skipping stops: the stations the train will not call at. For partly cancelled ones, whatever their
   * status: the stations left without the train and without its replacement.
   */
  skippedStationIds: z.array(StationId).optional(),
  /**
   * For a partly cancelled run: the one stretch neither it nor its replacement covers, from the last station still
   * served to the next one that is (or the end of the run). Absent when there is none, or more than one.
   */
  notRunning: z.object({ fromStationId: StationId, toStationId: StationId }).optional(),
  /** The train Israel Railways runs in place of the cancelled part. It is not listed among the extra trains. */
  replacement: z
    .object({
      trainNumber: z.number().int().nonnegative(),
      originStationId: StationId,
      destinationStationId: StationId,
      departureTime: NaiveIso,
    })
    .optional(),
})

export const DisruptionSectionSchema = z.object({
  fromStationId: StationId,
  toStationId: StationId,
  /**
   * The stations the disruption concerns, in the line's station order. For a stretch with no
   * service (suspension, curtailment, cancellations) that is every station of it, inclusive; for
   * `skippedStops` only the stations trains pass without stopping, which need not be adjacent. A curtailment
   * that leaves out a single station lists it alone, while from/to also name the last station before it.
   */
  stationIds: z.array(StationId).min(1),
})

/** One way around the disruption that Israel Railways offers. */
export const TravelAlternativeSchema = z.object({
  mode: z.enum(TRANSPORT_MODES),
  /** Whether Israel Railways says it costs nothing (shuttle buses usually do). */
  free: z.boolean(),
  description: LocalizedTextSchema,
})

export const DisruptionSchema = z.object({
  /** Stable within a response (kind + section), for list keys. */
  id: z.string(),
  kind: z.enum(DISRUPTION_KINDS),
  /** What this disruption alone would make the line's level. */
  level: z.enum(SERVICE_STATUS_LEVELS),
  /** The stretch of the line the map should flag; null when it concerns the whole line or single trains. */
  section: DisruptionSectionSchema.nullable(),
  /** Live trains the disruption concerns. Empty for an announcement no live train has confirmed yet. */
  trains: z.array(AffectedTrainSchema),
  /**
   * Set on `skippedStops` when its trains are cancelled on part of their route rather than passing stations. The
   * section is then the stations left without them. A flag and not a kind of its own, which apps that don't know it
   * would show as delays.
   */
  partlyCancelled: z.literal(true).optional(),
  source: z.enum(DISRUPTION_SOURCES),
  /** Why, in a few words ("Infrastructure works"), when Israel Railways says. Announcements only. */
  reason: LocalizedTextSchema.optional(),
  /** Ways around it Israel Railways offers, when it does. Announcements only. */
  alternatives: z.array(TravelAlternativeSchema).optional(),
  /** Israel Railways' page about it, when there is one. */
  link: z.string().url().optional(),
  /** When the announced disruption is in force (naive wall-clock); `to` is null when open-ended. */
  validity: z.object({ from: NaiveIso, to: NaiveIso.nullable(), ...GivenTimes }).optional(),
})

export const LineStatusSchema = z.object({
  /** Catalogue line id (see status/lines.ts), e.g. "2" for Binyamina – Ashkelon. */
  lineId: z.string(),
  level: z.enum(SERVICE_STATUS_LEVELS),
  /** Worst first. Empty when the service is good (or there is no data). */
  disruptions: z.array(DisruptionSchema),
  trains: z.object({
    /** Runs whose schedule overlaps the status window. */
    active: z.number().int().nonnegative(),
    delayed: z.number().int().nonnegative(),
    cancelled: z.number().int().nonnegative(),
    maxDelayMinutes: z.number().int().nonnegative(),
  }),
  /** Catalogue echo so a client with an older line catalogue can still render the row. */
  line: z.object({
    badge: z.string(),
    color: z.string(),
    name: z.object({ he: z.string(), en: z.string() }),
    stationIds: z.array(StationId),
  }),
})

/** What an announced change is about: service worse than usual, trains added or retimed, or something at a station. */
export const SERVICE_UPDATE_CATEGORIES = ["disruption", "service", "station"] as const

export type ServiceUpdateCategory = (typeof SERVICE_UPDATE_CATEGORIES)[number]

/**
 * A change Israel Railways announced, in force or still to come, for the Updates tab. It does not count towards any
 * level: what of it the lines can show is also in their disruptions while it lasts.
 */
export const ServiceUpdateSchema = z.object({
  /** Stable for the same announcement and unique in the list, for list keys. */
  id: z.string(),
  category: z.enum(SERVICE_UPDATE_CATEGORIES),
  status: z.enum(["current", "upcoming"]),
  /** In force, bad for service, and on no line: the status screen shows it above the lines too. */
  prominent: z.boolean(),
  /** A few words, without the dates. */
  title: LocalizedTextSchema,
  /** Why, in a few words ("Infrastructure works"), when Israel Railways says. */
  reason: LocalizedTextSchema.optional(),
  /** A sentence or two. */
  summary: LocalizedTextSchema,
  /** The specifics, a point each. */
  details: z.array(LocalizedTextSchema),
  /** The catalogue lines whose trains change. */
  lineIds: z.array(z.string()),
  /**
   * The stretches with no trains during `validity`, for the map: one of `lineIds` and the part of it. As in a
   * disruption, the section is inclusive; its ends are where trains turn back, unless they are the line's own.
   */
  closures: z.array(z.object({ lineId: z.string(), section: DisruptionSectionSchema })),
  /** The stations closed to passengers during `validity`, whether or not trains run through them. */
  closedStationIds: z.array(StationId),
  /** The stations it is for, whose cards show it: those it names, those closed, and those on a stretch with no trains. */
  stationIds: z.array(StationId),
  /** The announcements it was read from, by their ids among a station's `notices`: it says the same in our words. */
  noticeIds: z.array(z.string()),
  /**
   * The period it is in, or its next one (naive wall-clock); `to` is null when open-ended, and `from` when it is in
   * force and Israel Railways does not say since when.
   */
  validity: z.object({ from: NaiveIso.nullable(), to: NaiveIso.nullable(), ...GivenTimes }),
  /** Israel Railways' page about it, when there is one. */
  link: z.string().url().optional(),
})

export const ServiceStatusSnapshotSchema = z.object({
  schemaVersion: z.literal(1),
  /** Real UTC time the response was computed. */
  generatedAt: z.string(),
  /** The Israel civil date the status describes. */
  serviceDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  realtime: z.object({
    /** False when the SIRI snapshot is missing or stale — every line is then `unknown` or `noService`. */
    available: z.boolean(),
    /** Real UTC time of the poll behind the snapshot, when there is one. */
    updatedAt: z.string().nullable(),
  }),
  announcements: z.object({
    /** Real UTC time Israel Railways' updates were last read into the status, when they have been. */
    updatedAt: z.string().nullable(),
  }),
  timetable: z.object({
    /** Real UTC time Israel Railways' timetable was last compared with the schedule, when it has been. */
    checkedAt: z.string().nullable(),
    /** False when the last comparison is missing or too old to trust. */
    available: z.boolean(),
  }),
  network: z.object({
    /** The worst level of any line that has service right now. */
    level: z.enum(SERVICE_STATUS_LEVELS),
    counts: z.record(z.enum(SERVICE_STATUS_LEVELS), z.number().int().nonnegative()),
  }),
  /** One entry per catalogue line, in catalogue order. */
  lines: z.array(LineStatusSchema),
  /** Every announced change: in force now first, then upcoming by date. */
  updates: z.array(ServiceUpdateSchema),
})

export type LocalizedText = z.infer<typeof LocalizedTextSchema>
export type TravelAlternative = z.infer<typeof TravelAlternativeSchema>
export type AffectedTrain = z.infer<typeof AffectedTrainSchema>
export type DisruptionSection = z.infer<typeof DisruptionSectionSchema>
export type Disruption = z.infer<typeof DisruptionSchema>
export type ServiceUpdate = z.infer<typeof ServiceUpdateSchema>
export type LineStatus = z.infer<typeof LineStatusSchema>
export type ServiceStatusSnapshot = z.infer<typeof ServiceStatusSnapshotSchema>

/** Compare two levels: positive when `a` is worse than `b`. */
export const compareLevels = (a: ServiceStatusLevel, b: ServiceStatusLevel): number =>
  SERVICE_STATUS_LEVELS.indexOf(a) - SERVICE_STATUS_LEVELS.indexOf(b)

/** The worst of the levels; undefined for none. */
export const worstLevel = (levels: Iterable<ServiceStatusLevel>): ServiceStatusLevel | undefined => {
  let worst: ServiceStatusLevel | undefined
  for (const level of levels) if (worst === undefined || compareLevels(level, worst) > 0) worst = level
  return worst
}

/** Something is wrong on the line (as opposed to fine, not running, or not known). */
export const isDisruptedLevel = (level: ServiceStatusLevel): boolean =>
  level === "minorDelays" || level === "severeDelays" || level === "partSuspended" || level === "suspended"
