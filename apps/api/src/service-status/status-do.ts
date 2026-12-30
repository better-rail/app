/**
 * status-do.ts — the service-status gatherer, as a singleton Durable Object.
 *
 * What `bun run service-status` was on Railway: every few minutes it gathers
 * what the live feed cannot tell about the network's health and publishes it
 * to its storage, where the API reads it (state.ts) and lays it over the
 * status (status/service-status.ts):
 *
 * - announcements.ts: Israel Railways' published service updates, read into
 *   planned disruptions, and into the list of announced changes, by a Claude
 *   model whenever they change;
 * - timetable.ts: Israel Railways' own timetable compared with the GTFS
 *   schedule, for trains gone missing (cancelled), lost stops or extra runs.
 *
 * It also keeps the record of what the status was (history.ts, in D1), which
 * nothing else does: every source above only holds its latest state; and of
 * what Israel Railways told passengers (notices.ts, likewise).
 *
 * All are tasks on one alarm (utils/alarm-tasks.ts); the minute cron re-arms
 * it if it was ever lost. The gathering needs the rail API (RAIL_URL, RAIL_API_KEY),
 * the announcements Claude too.
 */
import { DurableObject } from "cloudflare:workers"

import { config } from "../config"
import { logNames, logger } from "../logs"
import { isRailApiConfigured } from "../requests/rail-api"
import { bindRuntime, type Env } from "../runtime"
import { AlarmTasks } from "../utils/alarm-tasks"
import { fetchAnnouncements, isAnnouncementsConfigured, pollAnnouncements } from "./announcements"
import { createHistoryRecorder } from "./history"
import { recordNotices } from "./notices"
import {
  ANNOUNCEMENTS_KEY,
  ANNOUNCEMENTS_MAX_AGE_MS,
  type AnnouncementsState,
  TIMETABLE_DETAILS_KEY,
  TIMETABLE_KEY,
} from "./state"
import { type TimetableCheck, type TimetableDetails, carryDelays, runTimetableCheck } from "./timetable"

/** The check is only trusted while fresh (timetableStaleSeconds); the TTL just tidies up after the gatherer. */
const TIMETABLE_TTL_MS = 60 * 60_000
const MAX_BACKOFF_MS = 30 * 60_000
/** Shorter than the others': what the recorder misses is lost, and it only talks to our own storage. */
const HISTORY_MAX_BACKOFF_MS = 5 * 60_000

type Stamped<T> = { value: T; expiresAt: number }

let announcedIdle = false

export class ServiceStatusDO extends DurableObject<Env> {
  private readonly history = createHistoryRecorder({
    announcements: () => this.getAnnouncements(),
    timetable: () => this.getTimetableCheck(),
    details: () => this.readStamped<TimetableDetails>(TIMETABLE_DETAILS_KEY),
  })

  private readonly tasks = new AlarmTasks(this.ctx.storage, [
    {
      name: "announcements",
      everyMs: () => config.announcementsPollSeconds * 1000,
      maxBackoffMs: MAX_BACKOFF_MS,
      enabled: () => {
        const configured = isAnnouncementsConfigured()
        if (!configured && !announcedIdle) {
          announcedIdle = true
          if (config.env === "production") logger.error(logNames.announcements.skipped)
          else logger.info(logNames.announcements.skipped)
        }
        return configured
      },
      run: () =>
        pollAnnouncements({
          previous: () => this.readStamped<AnnouncementsState>(ANNOUNCEMENTS_KEY),
          // The expiry is the backstop for when the gatherer is gone for good
          write: (state) =>
            this.writeStamped(ANNOUNCEMENTS_KEY, state, ANNOUNCEMENTS_MAX_AGE_MS, logNames.announcements.writeFailed),
        }),
      log: { failed: logNames.announcements.extractFailed, recovered: logNames.announcements.recovered },
    },
    {
      name: "timetable",
      everyMs: () => config.timetableCheckSeconds * 1000,
      maxBackoffMs: MAX_BACKOFF_MS,
      initialDelayMs: 5_000,
      run: () =>
        runTimetableCheck({
          write: async (check, details) => {
            await this.writeStamped(TIMETABLE_KEY, check, TIMETABLE_TTL_MS, logNames.timetableCheck.writeFailed)
            const previous = await this.readStamped<TimetableDetails>(TIMETABLE_DETAILS_KEY)
            await this.writeStamped(
              TIMETABLE_DETAILS_KEY,
              carryDelays(previous, details),
              TIMETABLE_TTL_MS,
              logNames.timetableCheck.writeFailed,
            )
          },
        }),
      log: { failed: logNames.timetableCheck.failed, recovered: logNames.timetableCheck.recovered },
    },
    {
      name: "history",
      everyMs: () => config.statusHistorySeconds * 1000,
      maxBackoffMs: HISTORY_MAX_BACKOFF_MS,
      // After the first timetable check, so the first record already has it.
      initialDelayMs: 30_000,
      run: () => this.history.record(),
      log: { failed: logNames.statusHistory.failed, recovered: logNames.statusHistory.recovered },
    },
    {
      name: "notices",
      everyMs: () => config.noticesPollSeconds * 1000,
      maxBackoffMs: MAX_BACKOFF_MS,
      initialDelayMs: 45_000,
      run: () =>
        recordNotices(
          () => this.getTimetableCheck(),
          () => this.getAnnouncements(),
          async () => (await fetchAnnouncements((await this.getAnnouncements())?.extras)).items,
        ),
      log: { failed: logNames.statusHistory.noticesFailed, recovered: logNames.statusHistory.noticesRecovered },
    },
  ])

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env)
    bindRuntime(env)
  }

  // --- what the API and the cron call ------------------------------------------

  /** Start gathering (idempotent); false when the rail API isn't configured. */
  async ensureRunning(): Promise<boolean> {
    if (!isRailApiConfigured()) {
      logger.info(logNames.serviceStatus.disabled)
      return false
    }
    if ((await this.ctx.storage.getAlarm()) === null) {
      logger.info(logNames.serviceStatus.started, {
        announcementsEverySeconds: config.announcementsPollSeconds,
        timetableEverySeconds: config.timetableCheckSeconds,
        model: isAnnouncementsConfigured() ? config.anthropicModel : null,
      })
    }
    await this.tasks.ensureRunning()
    return true
  }

  /** What the model last read out of Israel Railways' updates; null before the first read (or once expired). */
  async getAnnouncements(): Promise<AnnouncementsState | null> {
    return this.readStamped<AnnouncementsState>(ANNOUNCEMENTS_KEY)
  }

  /** The latest comparison of Israel Railways' timetable with the schedule. */
  async getTimetableCheck(): Promise<TimetableCheck | null> {
    return this.readStamped<TimetableCheck>(TIMETABLE_KEY)
  }

  /** The tasks' schedules, for the debug routes. */
  async getTaskStatus() {
    return this.tasks.status()
  }

  /** Run one task now (tests, operator routes). */
  async runNow(name: "announcements" | "timetable" | "history" | "notices"): Promise<unknown> {
    return this.tasks.runNow(name)
  }

  // --- the loop ----------------------------------------------------------------

  async alarm() {
    await this.tasks.onAlarm()
  }

  // --- storage with expiry (what redis' EX did) ---------------------------------

  private async writeStamped<T>(key: string, value: T, ttlMs: number, failedLog: string) {
    try {
      await this.ctx.storage.put<Stamped<T>>(key, { value, expiresAt: Date.now() + ttlMs })
    } catch (error) {
      logger.error(failedLog, { error, key })
    }
  }

  private async readStamped<T>(key: string): Promise<T | null> {
    const stamped = await this.ctx.storage.get<Stamped<T>>(key)
    if (!stamped || stamped.expiresAt <= Date.now()) return null
    return stamped.value
  }
}
