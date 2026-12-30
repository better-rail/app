/**
 * alerts-do.ts — push subscriptions and their watchers, as a singleton Durable Object.
 *
 * Holds what every device asked to hear about — the station alerts (a device's
 * stations and lines) — and what each was told so far, and runs the check that
 * pushes about them on its alarm (utils/alarm-tasks.ts):
 * station-alerts/watcher.ts. The routes write subscriptions over RPC; the minute
 * cron re-arms the alarm if it was ever lost.
 *
 * Shared state and real riders' push tokens, so like ride tracking it is
 * opt-in: STATION_ALERTS_ENABLED=false (Previews, local runs) closes the routes
 * and stops the checks.
 */
import { DurableObject } from "cloudflare:workers"

import { config } from "../config"
import { logNames, logger } from "../logs"
import { bindRuntime, type Env } from "../runtime"
import { type StationAlertStore, createStationAlertStore } from "../station-alerts/store"
import { type CheckSummary, runStationAlertsCheck } from "../station-alerts/watcher"
import type { StationAlertSubscription } from "../types/station-alerts"
import { AlarmTasks } from "../utils/alarm-tasks"

/** The alerts Durable Object's name — there is exactly one. */
export const ALERTS_NAME = "alerts"

const MAX_BACKOFF_MS = 10 * 60_000

export class AlertsDO extends DurableObject<Env> {
  private readonly stationAlerts: StationAlertStore = createStationAlertStore(this.ctx.storage)

  private readonly tasks = new AlarmTasks(this.ctx.storage, [
    {
      name: "station-alerts",
      everyMs: () => config.stationAlertsCheckSeconds * 1000,
      maxBackoffMs: MAX_BACKOFF_MS,
      initialDelayMs: 5_000,
      enabled: () => config.stationAlertsEnabled,
      run: () => runStationAlertsCheck(this.stationAlerts),
      log: { failed: logNames.stationAlerts.checkFailed, recovered: logNames.stationAlerts.recovered },
    },
  ])

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env)
    bindRuntime(env)
  }

  // --- what the API and the cron call ------------------------------------------

  /** Start watching (idempotent); false while the feature is off. */
  async ensureRunning(): Promise<boolean> {
    if (!config.stationAlertsEnabled) return false
    if ((await this.ctx.storage.getAlarm()) === null) {
      logger.info(logNames.stationAlerts.started, { everySeconds: config.stationAlertsCheckSeconds })
    }
    await this.tasks.ensureRunning()
    return true
  }

  /** PUT /station-alerts */
  async subscribeStationAlerts(subscription: StationAlertSubscription): Promise<void> {
    // The app sends its full list every time; one entry per station, the last wins
    const stations = [...new Map(subscription.stations.map((choice) => [choice.stationId, choice])).values()]
    await this.stationAlerts.writeSubscription({ ...subscription, stations, updatedAt: new Date().toISOString() })
    logger.info(logNames.stationAlerts.subscribed, { provider: subscription.provider, items: stations.length })
  }

  /** DELETE /station-alerts: forget the device. */
  async unsubscribeStationAlerts(token: string): Promise<void> {
    await this.stationAlerts.removeSubscription(token)
    logger.info(logNames.stationAlerts.unsubscribed)
  }

  /** The check now (tests, operator routes). */
  async runChecks(): Promise<{ stationAlerts: CheckSummary }> {
    return { stationAlerts: (await this.tasks.runNow("station-alerts")) as CheckSummary }
  }

  /** How many devices are subscribed, and the tasks' schedules, for the debug routes. */
  async getStatus() {
    return {
      stationAlerts: (await this.stationAlerts.readSubscriptions()).length,
      tasks: await this.tasks.status(),
    }
  }

  // --- the loop ----------------------------------------------------------------

  async alarm() {
    await this.tasks.onAlarm()
  }
}
